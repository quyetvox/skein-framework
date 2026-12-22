import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:skein/skein.dart';

import 'models.dart';
import 'store.dart';

/// Handler executed for a claimed background job.
typedef JobHandler = FutureOr<void> Function(
  JobEnvelope job,
  CancellationToken cancellationToken,
);

/// Async background job runner that polls a [JobStore] on the main isolate.
///
/// CPU-heavy steps inside a handler should be offloaded to the host app's
/// `SkeinApp.worker.run(...)` pool.
class JobRunner {
  /// Creates a [JobRunner].
  JobRunner({
    required this.store,
    JobConfig? config,
    SkeinLogger? logger,
    DateTime Function()? clock,
    Random? random,
  })  : config = config ?? JobConfig(),
        _logger = logger ?? const NoopLogger(),
        _clock = clock ?? _defaultClock,
        _random = random ?? Random();

  static DateTime _defaultClock() => DateTime.now().toUtc();

  /// Backing job storage port.
  final JobStore store;

  /// Active runner configuration.
  final JobConfig config;

  final SkeinLogger _logger;
  final DateTime Function() _clock;
  final Random _random;
  final Map<String, JobHandler> _handlers = <String, JobHandler>{};
  final Set<Future<void>> _inFlight = <Future<void>>{};

  Timer? _pollTimer;
  bool _running = false;
  bool _polling = false;
  final CancellationTokenSource _shutdownCancel = CancellationTokenSource();

  /// Whether the poll loop is currently active.
  bool get isRunning => _running;

  /// Number of jobs currently executing on this runner.
  int get inFlightCount => _inFlight.length;

  /// Registers a handler for jobs named [name].
  void register(String name, JobHandler handler) {
    if (name.trim().isEmpty) {
      throw ArgumentError.value(name, 'name', 'Must not be empty.');
    }
    _handlers[name] = handler;
  }

  /// Validates and enqueues a job payload into [store].
  Future<String> enqueue(
    String name,
    Map<String, Object?> payload, {
    String? idempotencyKey,
    int? maxAttempts,
    Duration delay = Duration.zero,
  }) async {
    if (name.trim().isEmpty) {
      throw ArgumentError.value(name, 'name', 'Must not be empty.');
    }
    if (delay < Duration.zero) {
      throw ArgumentError.value(delay, 'delay', 'Must not be negative.');
    }
    final payloadJson = jsonEncode(payload);
    final payloadBytes = utf8.encode(payloadJson).length;
    if (payloadBytes > config.maxPayloadBytes) {
      throw ArgumentError.value(
        payloadBytes,
        'payload',
        'Encoded payload ($payloadBytes bytes) exceeds maxPayloadBytes (${config.maxPayloadBytes}).',
      );
    }
    return store.enqueue(
      name: name,
      payloadJson: payloadJson,
      maxAttempts: maxAttempts ?? config.maxAttempts,
      availableAt: _clock().add(delay),
      idempotencyKey: idempotencyKey,
    );
  }

  /// Starts the background polling loop.
  void start() {
    if (_running) {
      return;
    }
    _running = true;
    _schedulePoll(Duration.zero);
  }

  /// Runs a single poll iteration immediately (useful in deterministic tests).
  Future<int> pollOnce() async {
    if (_polling) {
      return 0;
    }
    final capacity = config.concurrency - _inFlight.length;
    if (capacity <= 0) {
      return 0;
    }
    _polling = true;
    try {
      final jobs = await store.claim(
        limit: capacity,
        now: _clock(),
        visibilityTimeout: config.visibilityTimeout,
      );
      for (final job in jobs) {
        late final Future<void> task;
        task = _execute(job).whenComplete(() {
          _inFlight.remove(task);
        });
        _inFlight.add(task);
      }
      return jobs.length;
    } finally {
      _polling = false;
    }
  }

  /// Stops claiming new jobs and waits for in-flight jobs up to
  /// [JobConfig.shutdownTimeout].
  Future<void> stop() async {
    _running = false;
    _pollTimer?.cancel();
    _pollTimer = null;
    if (_inFlight.isEmpty) {
      return;
    }
    try {
      await Future.wait(List<Future<void>>.of(_inFlight))
          .timeout(config.shutdownTimeout);
    } on TimeoutException {
      _shutdownCancel.cancel(CancellationReason.serverShutdown);
    }
  }

  void _schedulePoll(Duration delay) {
    if (!_running) {
      return;
    }
    _pollTimer?.cancel();
    _pollTimer = Timer(delay, () async {
      if (!_running) {
        return;
      }
      var claimed = 0;
      try {
        claimed = await pollOnce();
      } catch (error, stackTrace) {
        _logger.log(
          LogRecord(
            level: LogLevel.error,
            message: 'Job poll failed.',
            error: error,
            stackTrace: stackTrace,
          ),
        );
      }
      if (_running) {
        _schedulePoll(claimed > 0 ? Duration.zero : config.pollInterval);
      }
    });
  }

  Future<void> _execute(JobEnvelope job) async {
    final handler = _handlers[job.name];
    if (handler == null) {
      await store.moveToDeadLetter(
        job.id,
        error: 'No handler registered for job "${job.name}".',
      );
      return;
    }

    try {
      await handler(job, _shutdownCancel.token);
      await store.ack(job.id);
    } catch (error) {
      final errorMessage = error.toString();
      if (job.attempts >= job.maxAttempts) {
        await store.moveToDeadLetter(job.id, error: errorMessage);
      } else {
        final nextAt = _clock().add(_computeBackoff(job.attempts));
        await store.retry(
          job.id,
          nextAvailableAt: nextAt,
          error: errorMessage,
        );
      }
    }
  }

  Duration _computeBackoff(int attempts) {
    final exp = attempts <= 1 ? 0 : (attempts - 1).clamp(0, 20);
    final baseMs = config.baseBackoff.inMilliseconds;
    final maxMs = config.maxBackoff.inMilliseconds;
    final rawMs = min(maxMs, baseMs * (1 << exp));
    // Add up to 20% jitter to avoid thundering-herd retries.
    final jitterMs = (_random.nextDouble() * rawMs * 0.2).round();
    return Duration(milliseconds: min(maxMs, rawMs + jitterMs));
  }
}
