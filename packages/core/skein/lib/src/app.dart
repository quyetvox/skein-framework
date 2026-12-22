import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'cancellation.dart';
import 'config.dart';
import 'container.dart';
import 'context.dart';
import 'cors.dart';
import 'errors.dart';
import 'health.dart';
import 'http.dart';
import 'logging.dart';
import 'module.dart';
import 'router.dart';
import 'worker.dart';

final class _RoutePatternSlot {
  String? value;
}

final _routePatternSlotKey =
    ContextKey<_RoutePatternSlot>('skein.routePatternSlot');

/// Core application container that manages modules, middleware, routing,
/// health/readiness, graceful shutdown, and the underlying `dart:io`
/// [HttpServer].
///
/// Every [SkeinApp] owns its own state; no hidden process-global singletons
/// are used.
class SkeinApp {
  /// Creates a [SkeinApp] with optional [config] and [logger].
  SkeinApp({
    this.config = const SkeinConfig(),
    SkeinLogger? logger,
  })  : logger = logger ?? const NoopLogger(),
        worker = Worker(workers: config.workers, config: config.workerConfig),
        _instanceSalt = _generateSalt() {
    container.registerSingleton<Worker>(worker);
  }

  /// Security and runtime configuration.
  final SkeinConfig config;

  /// Structured logger sink for this application instance.
  final SkeinLogger logger;

  /// Application dependency injection container.
  final Container container = Container();

  /// Per-application isolate worker pool for CPU-bound tasks.
  ///
  /// When [SkeinConfig.workers] is `0` (default), no isolates are spawned and
  /// tasks execute inline on the calling isolate. When `> 0`, the pool is
  /// started automatically during [initialize] / [start] (or lazily on first
  /// [Worker.run]) and drained/disposed automatically during [close].
  final Worker worker;

  /// Application HTTP router.
  final Router router = Router();

  /// Health and readiness registry for this application instance.
  final HealthRegistry health = HealthRegistry();

  final List<SkeinModule> _modules = [];
  final List<Middleware> _middlewares = [];
  final List<RequestObserver> _observers = [];
  final Set<CancellationTokenSource> _activeRequests = {};
  final String _instanceSalt;

  List<SkeinModule> _bootedModules = const [];
  bool _initialized = false;
  bool _shuttingDown = false;
  int _requestSequence = 0;
  Completer<void>? _drainCompleter;
  HttpServer? _server;

  /// The active [HttpServer] once [start] has been called.
  HttpServer? get server => _server;

  /// Number of HTTP requests currently in flight on this instance.
  int get inFlightRequests => _activeRequests.length;

  /// Registers a [SkeinModule] to be initialized when the app starts.
  void use(SkeinModule module) {
    if (_initialized) {
      throw StateError('Cannot register modules after SkeinApp has started.');
    }
    if (_modules.any((m) => m.name == module.name)) {
      throw ArgumentError('Duplicate module name: "${module.name}".');
    }
    _modules.add(module);
  }

  /// Adds a global [Middleware] to the request pipeline.
  void useMiddleware(Middleware middleware) {
    _middlewares.add(middleware);
  }

  /// Registers an instrumentation [observer] invoked after each request.
  void addRequestObserver(RequestObserver observer) {
    _observers.add(observer);
  }

  /// Registers standard liveness (`[livenessPath]`) and readiness
  /// (`[readinessPath]`) endpoints on [router].
  void enableHealthEndpoints({
    String livenessPath = '/healthz',
    String readinessPath = '/readyz',
  }) {
    router.get(livenessPath, (_) {
      final report = health.checkLiveness();
      return SkeinResponse.json(report.toJson(), statusCode: HttpStatus.ok);
    });

    router.get(readinessPath, (req) async {
      final report = await health.checkReadiness(req.cancellationToken);
      return SkeinResponse.json(
        report.toJson(),
        statusCode:
            report.healthy ? HttpStatus.ok : HttpStatus.serviceUnavailable,
      );
    });
  }

  /// Resolves module dependencies, runs [SkeinModule.register], and then
  /// [SkeinModule.boot] in dependency order.
  ///
  /// Calling [initialize] multiple times is a no-op.
  Future<void> initialize() async {
    if (_initialized) {
      return;
    }

    final ordered = _resolveModuleOrder(_modules);
    for (final module in ordered) {
      await module.register(container);
    }
    for (final module in ordered) {
      await module.boot(this);
    }

    if (worker.workers > 0) {
      health.registerReadinessCheck('worker_pool', (_) {
        final ready = worker.isReady;
        final m = worker.metrics;
        return HealthCheckResult(
          healthy: ready,
          details: ready
              ? 'workers=${m.workersReady}/${m.workersConfigured} queue=${m.queueDepth}'
              : 'worker pool not ready (${m.workersReady}/${m.workersConfigured})',
        );
      });
      await worker.start();
    }

    _bootedModules = ordered;
    _initialized = true;
  }

  /// Initializes all modules and starts listening for HTTP requests.
  Future<HttpServer> start({
    Object? address,
    int port = 8080,
    bool shared = false,
  }) async {
    await initialize();

    final bindAddress = address ?? InternetAddress.loopbackIPv4;
    final server = await HttpServer.bind(bindAddress, port, shared: shared);
    server.idleTimeout = config.idleTimeout;
    _server = server;
    _shuttingDown = false;
    health.markReady();

    unawaited(_serve(server));
    return server;
  }

  /// Performs graceful shutdown: marks the instance not-ready, drains active
  /// requests up to [gracePeriod] (or [SkeinConfig.shutdownGracePeriod]),
  /// closes the HTTP server, and disposes modules in reverse dependency order.
  Future<void> close({
    bool force = false,
    Duration? gracePeriod,
  }) async {
    _shuttingDown = true;
    health.markNotReady();

    final effectiveGrace = gracePeriod ?? config.shutdownGracePeriod;
    final server = _server;
    _server = null;

    if (!force && _activeRequests.isNotEmpty) {
      _drainCompleter ??= Completer<void>();
      try {
        await _drainCompleter!.future.timeout(effectiveGrace);
      } on TimeoutException {
        for (final source
            in List<CancellationTokenSource>.of(_activeRequests)) {
          source.cancel(CancellationReason.serverShutdown);
        }
      }
    } else if (force) {
      for (final source in List<CancellationTokenSource>.of(_activeRequests)) {
        source.cancel(CancellationReason.serverShutdown);
      }
    }

    if (server != null) {
      await server.close(force: force || _activeRequests.isNotEmpty);
    }

    if (worker.workers > 0 || worker.isStarted) {
      await worker.dispose();
    }

    for (final module in _bootedModules.reversed) {
      await module.dispose();
    }
    _bootedModules = const [];
    _initialized = false;
    _drainCompleter = null;
  }

  /// Subscribes to `SIGTERM` (and optionally `SIGINT`) to trigger graceful
  /// [close] in container deployments.
  ///
  /// Returns a callback that cancels the signal subscriptions.
  Future<void> Function() listenForShutdownSignals({
    bool includeSigint = true,
    void Function()? onShutdownComplete,
  }) {
    final subs = <StreamSubscription<ProcessSignal>>[];

    void handleSignal(ProcessSignal signal) {
      ScopedLogger(sink: logger, instanceName: config.instanceName).info(
        'Received shutdown signal, starting graceful shutdown.',
        fields: {'signal': signal.toString()},
      );
      unawaited(
        close().then((_) => onShutdownComplete?.call()),
      );
    }

    if (!Platform.isWindows) {
      subs.add(ProcessSignal.sigterm.watch().listen(handleSignal));
    }
    if (includeSigint) {
      subs.add(ProcessSignal.sigint.watch().listen(handleSignal));
    }

    return () async {
      for (final sub in subs) {
        await sub.cancel();
      }
    };
  }

  Future<void> _serve(HttpServer server) async {
    final pipeline = _buildPipeline();

    await for (final rawRequest in server) {
      unawaited(_handleRawRequest(rawRequest, pipeline));
    }
  }

  Handler _buildPipeline() {
    Handler handler = (req) => router.handle(
          req,
          onMatch: (pattern) {
            req.context.get(_routePatternSlotKey)?.value = pattern;
          },
        );
    for (final middleware in _middlewares.reversed) {
      handler = middleware(handler);
    }
    if (config.cors != null) {
      handler = corsMiddleware(config.cors!)(handler);
    }
    return handler;
  }

  Future<void> _handleRawRequest(
    HttpRequest rawRequest,
    Handler pipeline,
  ) async {
    final sw = Stopwatch()..start();
    final requestId = _resolveRequestId(rawRequest);
    final startedAt = DateTime.now().toUtc();
    final deadline = RequestDeadline.fromTimeout(config.requestTimeout);
    final cancelSource = CancellationTokenSource();
    final scopedLogger = ScopedLogger(
      sink: logger,
      requestId: requestId,
      instanceName: config.instanceName,
    );

    if (_shuttingDown) {
      final response = defaultErrorResponse(
        const ServiceUnavailableException('Server is shutting down.'),
        instance: rawRequest.uri.path,
        debug: config.debug,
        requestId: requestId,
      );
      await _writeResponse(rawRequest.response, response, requestId);
      cancelSource.dispose();
      return;
    }

    _activeRequests.add(cancelSource);

    final routeSlot = _RoutePatternSlot();
    final context = RequestContext(
      requestId: requestId,
      startedAt: startedAt,
      deadline: deadline,
      cancellationToken: cancelSource.token,
      logger: scopedLogger,
      attributes: {_routePatternSlotKey: routeSlot},
    );

    final request = SkeinRequest(
      raw: rawRequest,
      container: container,
      maxBodyBytes: config.maxBodyBytes,
      bodyReadTimeout: config.bodyReadTimeout,
      context: context,
    );

    SkeinResponse response;
    Object? uncaughtError;
    try {
      response =
          await Future<SkeinResponse>.sync(() => pipeline(request)).timeout(
        config.requestTimeout,
        onTimeout: () {
          cancelSource.cancel(CancellationReason.timeout);
          throw const RequestTimeoutException(
            'Request exceeded the configured time limit.',
          );
        },
      );
    } catch (error, stackTrace) {
      uncaughtError = error;
      if (error is! HttpException) {
        scopedLogger.error(
          'Unhandled request error.',
          fields: {'method': request.method, 'path': request.path},
          error: error,
          stackTrace: stackTrace,
        );
      }
      response = defaultErrorResponse(
        error,
        instance: request.path,
        debug: config.debug,
        requestId: requestId,
      );
    }

    try {
      if (!response.isUpgraded) {
        await _writeResponse(rawRequest.response, response, requestId);
      }
    } catch (error, stackTrace) {
      cancelSource.cancel(CancellationReason.clientDisconnected);
      scopedLogger.warning(
        'Failed writing response to client.',
        fields: {'method': request.method, 'path': request.path},
        error: error,
      );
      uncaughtError ??= error;
      // Suppress socket close errors after logging.
      assert(() {
        // Keep stackTrace referenced in debug assertions if needed.
        return stackTrace.toString().isNotEmpty;
      }());
    } finally {
      sw.stop();
      cancelSource.dispose();
      _activeRequests.remove(cancelSource);
      if (_activeRequests.isEmpty &&
          _drainCompleter != null &&
          !_drainCompleter!.isCompleted) {
        _drainCompleter!.complete();
      }

      if (_observers.isNotEmpty) {
        final event = RequestMetricsEvent(
          requestId: requestId,
          method: request.method,
          path: request.path,
          routePattern: routeSlot.value,
          statusCode: response.statusCode,
          duration: sw.elapsed,
          instanceName: config.instanceName,
          error: uncaughtError,
        );
        for (final observer in _observers) {
          observer(event);
        }
      }
    }
  }

  String _resolveRequestId(HttpRequest rawRequest) {
    final incoming = rawRequest.headers.value(config.requestIdHeader)?.trim();
    if (incoming != null &&
        incoming.isNotEmpty &&
        incoming.length <= 128 &&
        RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(incoming)) {
      return incoming;
    }
    _requestSequence++;
    return '$_instanceSalt-$_requestSequence';
  }

  Future<void> _writeResponse(
    HttpResponse rawResponse,
    SkeinResponse response,
    String requestId,
  ) async {
    rawResponse.statusCode = response.statusCode;

    final lowerKeys = response.headers.keys.map((k) => k.toLowerCase()).toSet();
    for (final entry in config.securityHeaders.entries) {
      if (!lowerKeys.contains(entry.key.toLowerCase())) {
        rawResponse.headers.set(entry.key, entry.value);
      }
    }

    final reqIdKey = config.requestIdHeader.toLowerCase();
    if (!lowerKeys.contains(reqIdKey)) {
      rawResponse.headers.set(config.requestIdHeader, requestId);
    }

    for (final entry in response.headers.entries) {
      rawResponse.headers.set(entry.key, entry.value);
    }

    if (response.bodyStream != null) {
      await rawResponse.addStream(response.bodyStream!);
    } else if (response.bodyBytes.isNotEmpty) {
      rawResponse.add(response.bodyBytes);
    }
    await rawResponse.close();
  }

  static String _generateSalt() {
    final random = Random();
    final value = random.nextInt(1 << 30);
    return value.toRadixString(36);
  }

  static List<SkeinModule> _resolveModuleOrder(List<SkeinModule> modules) {
    final byName = {for (final m in modules) m.name: m};
    final visited = <String>{};
    final visiting = <String>{};
    final result = <SkeinModule>[];

    void visit(SkeinModule module) {
      if (visited.contains(module.name)) {
        return;
      }
      if (visiting.contains(module.name)) {
        throw StateError(
          'Circular module dependency detected involving "${module.name}".',
        );
      }

      visiting.add(module.name);
      for (final depName in module.dependsOn) {
        final dep = byName[depName];
        if (dep == null) {
          throw StateError(
            'Module "${module.name}" depends on missing module "$depName".',
          );
        }
        visit(dep);
      }
      visiting.remove(module.name);
      visited.add(module.name);
      result.add(module);
    }

    for (final module in modules) {
      visit(module);
    }
    return result;
  }
}
