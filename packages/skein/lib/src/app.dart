import 'dart:async';
import 'dart:io';

import 'config.dart';
import 'container.dart';
import 'http.dart';
import 'module.dart';
import 'router.dart';

/// Core application container that manages modules, middleware, routing,
/// and the underlying `dart:io` [HttpServer].
class SkeinApp {
  /// Creates a [SkeinApp] with optional [config].
  SkeinApp({this.config = const SkeinConfig()});

  /// Security and runtime configuration.
  final SkeinConfig config;

  /// Application dependency injection container.
  final Container container = Container();

  /// Application HTTP router.
  final Router router = Router();

  final List<SkeinModule> _modules = [];
  final List<Middleware> _middlewares = [];
  List<SkeinModule> _bootedModules = const [];
  bool _initialized = false;
  HttpServer? _server;

  /// The active [HttpServer] once [start] has been called.
  HttpServer? get server => _server;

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
    _server = server;

    unawaited(_serve(server));
    return server;
  }

  /// Stops the HTTP server (if running) and disposes modules in reverse order.
  Future<void> close({bool force = false}) async {
    final server = _server;
    _server = null;
    if (server != null) {
      await server.close(force: force);
    }

    for (final module in _bootedModules.reversed) {
      await module.dispose();
    }
    _bootedModules = const [];
    _initialized = false;
  }

  Future<void> _serve(HttpServer server) async {
    final pipeline = _buildPipeline();

    await for (final rawRequest in server) {
      unawaited(_handleRawRequest(rawRequest, pipeline));
    }
  }

  Handler _buildPipeline() {
    Handler handler = router.handle;
    for (final middleware in _middlewares.reversed) {
      handler = middleware(handler);
    }
    return handler;
  }

  Future<void> _handleRawRequest(
    HttpRequest rawRequest,
    Handler pipeline,
  ) async {
    final request = SkeinRequest(
      raw: rawRequest,
      container: container,
      maxBodyBytes: config.maxBodyBytes,
    );

    SkeinResponse response;
    try {
      response = await Future<SkeinResponse>.sync(() => pipeline(request))
          .timeout(config.requestTimeout);
    } on PayloadTooLargeException {
      response = SkeinResponse.json(
        {'error': 'Payload Too Large'},
        statusCode: HttpStatus.requestEntityTooLarge,
      );
    } on BadRequestException catch (e) {
      response = SkeinResponse.json(
        {'error': e.message},
        statusCode: HttpStatus.badRequest,
      );
    } on TimeoutException {
      response = SkeinResponse.json(
        {'error': 'Request Timeout'},
        statusCode: HttpStatus.requestTimeout,
      );
    } catch (_) {
      response = SkeinResponse.json(
        {'error': 'Internal Server Error'},
        statusCode: HttpStatus.internalServerError,
      );
    }

    await _writeResponse(rawRequest.response, response);
  }

  Future<void> _writeResponse(
    HttpResponse rawResponse,
    SkeinResponse response,
  ) async {
    rawResponse.statusCode = response.statusCode;

    final lowerKeys = response.headers.keys.map((k) => k.toLowerCase()).toSet();
    for (final entry in config.securityHeaders.entries) {
      if (!lowerKeys.contains(entry.key.toLowerCase())) {
        rawResponse.headers.set(entry.key, entry.value);
      }
    }

    for (final entry in response.headers.entries) {
      rawResponse.headers.set(entry.key, entry.value);
    }

    if (response.bodyBytes.isNotEmpty) {
      rawResponse.add(response.bodyBytes);
    }
    await rawResponse.close();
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
