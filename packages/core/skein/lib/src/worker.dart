import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

part 'worker_codec.dart';

/// Optional top-level or static initializer invoked once per worker isolate
/// during startup before the worker reports ready.
typedef WorkerInitializer = FutureOr<void> Function(Object? config);

/// Configuration for [Worker] isolate pool bounds, timeouts, and recovery.
class WorkerConfig {
  /// Creates a [WorkerConfig] with conservative production defaults.
  const WorkerConfig({
    this.maxQueue = 64,
    this.maxQueuedBytes = 64 * 1024 * 1024,
    this.queueTimeout = const Duration(seconds: 5),
    this.taskTimeout = const Duration(seconds: 15),
    this.shutdownTimeout = const Duration(seconds: 10),
    this.maxRestarts = 5,
    this.restartBackoff = const Duration(milliseconds: 200),
    this.maxRestartBackoff = const Duration(seconds: 5),
  });

  /// Suggested worker count based on available CPUs: `(cpus - 1)` clamped to
  /// `[1, 8]`.
  static int autoWorkers() {
    final cpus = Platform.numberOfProcessors;
    if (cpus <= 1) {
      return 1;
    }
    final computed = cpus - 1;
    return computed > 8 ? 8 : computed;
  }

  /// Maximum number of tasks waiting in the queue before throwing
  /// [WorkerOverloaded].
  final int maxQueue;

  /// Maximum total estimated payload bytes waiting in the queue before throwing
  /// [WorkerOverloaded].
  final int maxQueuedBytes;

  /// Maximum duration a task may wait in the queue before throwing
  /// [WorkerOverloaded].
  final Duration queueTimeout;

  /// Default maximum execution duration for a single task before killing the
  /// worker isolate and throwing [WorkerTimeout].
  final Duration taskTimeout;

  /// Maximum time [Worker.dispose] waits for in-flight tasks before forcibly
  /// killing remaining workers.
  final Duration shutdownTimeout;

  /// Maximum automatic worker restarts per slot after crashes or timeouts.
  final int maxRestarts;

  /// Initial backoff delay before respawning a crashed worker isolate.
  final Duration restartBackoff;

  /// Upper cap for exponential restart backoff.
  final Duration maxRestartBackoff;
}

/// Base class for all runtime errors emitted by [Worker].
sealed class WorkerException implements Exception {
  /// Creates a [WorkerException].
  const WorkerException(this.message);

  /// Human-readable diagnostic message safe for server logs.
  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

/// Thrown when the bounded queue is full or a task waits past `queueTimeout`.
final class WorkerOverloaded extends WorkerException {
  /// Creates a [WorkerOverloaded] error.
  const WorkerOverloaded([
    super.message = 'Worker queue is overloaded. Please retry later.',
  ]);
}

/// Thrown when a task exceeds its execution timeout and its worker isolate is
/// terminated and replaced.
final class WorkerTimeout extends WorkerException {
  /// Creates a [WorkerTimeout] error.
  const WorkerTimeout([
    super.message = 'Worker task exceeded the configured execution timeout.',
  ]);
}

/// Thrown when a worker isolate crashes or exits unexpectedly while running a
/// task.
final class WorkerCrashed extends WorkerException {
  /// Creates a [WorkerCrashed] error.
  const WorkerCrashed([
    super.message = 'Worker isolate terminated unexpectedly.',
  ]);
}

/// Thrown when a task is submitted while the pool is shutting down or disposed.
final class WorkerShutdown extends WorkerException {
  /// Creates a [WorkerShutdown] error.
  const WorkerShutdown([
    super.message = 'Worker pool is shutting down and cannot accept new tasks.',
  ]);
}

/// Thrown when a task throws an exception during execution.
///
/// Carries only [errorType] and [message] (no stack trace is leaked).
final class TaskFailed extends WorkerException {
  /// Creates a [TaskFailed] error.
  const TaskFailed({
    required this.errorType,
    required String message,
  }) : super(message);

  /// Runtime type name of the error thrown by the task.
  final String errorType;

  @override
  String toString() => 'TaskFailed($errorType): $message';
}

/// Point-in-time metrics snapshot for a [Worker].
class WorkerMetricsSnapshot {
  /// Creates a [WorkerMetricsSnapshot].
  const WorkerMetricsSnapshot({
    required this.workersConfigured,
    required this.workersReady,
    required this.workersBusy,
    required this.queueDepth,
    required this.queuedBytes,
    required this.totalSubmitted,
    required this.totalCompleted,
    required this.totalRejected,
    required this.totalQueueTimeouts,
    required this.totalTaskTimeouts,
    required this.totalFailed,
    required this.totalRetries,
    required this.totalWorkerRestarts,
  });

  /// Configured worker count (`0` means inline mode).
  final int workersConfigured;

  /// Number of worker isolates currently ready (idle or busy).
  final int workersReady;

  /// Number of worker isolates currently executing a task.
  final int workersBusy;

  /// Number of tasks waiting in the pull queue.
  final int queueDepth;

  /// Estimated payload bytes waiting in the pull queue.
  final int queuedBytes;

  /// Total tasks submitted since creation.
  final int totalSubmitted;

  /// Total tasks completed successfully.
  final int totalCompleted;

  /// Total tasks rejected due to queue limits.
  final int totalRejected;

  /// Total tasks that timed out waiting in the queue.
  final int totalQueueTimeouts;

  /// Total tasks that exceeded their execution timeout.
  final int totalTaskTimeouts;

  /// Total tasks that failed with an error or worker crash.
  final int totalFailed;

  /// Total automatic retries performed for `idempotent: true` tasks.
  final int totalRetries;

  /// Total worker isolate restarts performed after timeouts or crashes.
  final int totalWorkerRestarts;

  /// Serializes this snapshot to a JSON-encodable map.
  Map<String, Object?> toJson() => <String, Object?>{
        'workersConfigured': workersConfigured,
        'workersReady': workersReady,
        'workersBusy': workersBusy,
        'queueDepth': queueDepth,
        'queuedBytes': queuedBytes,
        'totalSubmitted': totalSubmitted,
        'totalCompleted': totalCompleted,
        'totalRejected': totalRejected,
        'totalQueueTimeouts': totalQueueTimeouts,
        'totalTaskTimeouts': totalTaskTimeouts,
        'totalFailed': totalFailed,
        'totalRetries': totalRetries,
        'totalWorkerRestarts': totalWorkerRestarts,
      };
}

/// Core isolate worker pool for CPU-bound tasks.
///
/// - When [workers] is `0` (default), no isolates are spawned and [run]
///   executes tasks inline on the calling isolate with identical validation and
///   timeout/error semantics.
/// - When [workers] is `> 0`, a fixed pool of isolates is lazily started on
///   first [run] (or eagerly during `SkeinApp.initialize()` / `start()`),
///   bounded by [WorkerConfig], and drained/disposed automatically on
///   `SkeinApp.close()`.
///
/// Every [Worker] owns its own isolate pool and queue state (no hidden
/// process-global singletons).
class Worker {
  /// Creates a [Worker] with [workers] isolates (must be `>= 0`).
  Worker({
    this.workers = 0,
    WorkerConfig? config,
  }) : config = config ?? const WorkerConfig() {
    if (workers < 0) {
      throw ArgumentError.value(workers, 'workers', 'Must be >= 0.');
    }
    if (this.config.maxQueue < 0) {
      throw ArgumentError.value(
        this.config.maxQueue,
        'config.maxQueue',
        'Must be >= 0.',
      );
    }
    if (this.config.maxQueuedBytes < 0) {
      throw ArgumentError.value(
        this.config.maxQueuedBytes,
        'config.maxQueuedBytes',
        'Must be >= 0.',
      );
    }
    if (this.config.maxRestarts < 0) {
      throw ArgumentError.value(
        this.config.maxRestarts,
        'config.maxRestarts',
        'Must be >= 0.',
      );
    }
  }

  /// Number of worker isolates. `0` runs tasks inline without spawning.
  final int workers;

  /// Pool bounds, timeout, and restart configuration.
  final WorkerConfig config;

  final List<_StartHook> _startHooks = [];
  final Queue<_QueuedTask> _queue = Queue<_QueuedTask>();
  final List<_WorkerSlot> _slots = [];
  final Queue<_WorkerSlot> _idleSlots = Queue<_WorkerSlot>();

  bool _started = false;
  bool _disposing = false;
  bool _disposed = false;
  int _taskSeq = 0;
  int _queuedBytes = 0;
  int _totalSubmitted = 0;
  int _totalCompleted = 0;
  int _totalRejected = 0;
  int _totalQueueTimeouts = 0;
  int _totalTaskTimeouts = 0;
  int _totalFailed = 0;
  int _totalRetries = 0;
  int _totalWorkerRestarts = 0;
  Completer<void>? _startCompleter;
  Completer<void>? _drainCompleter;

  /// Whether the pool has finished starting.
  bool get isStarted => _started;

  /// Whether this worker is ready to execute tasks.
  bool get isReady {
    if (_disposing || _disposed) {
      return false;
    }
    if (workers == 0) {
      return true;
    }
    return _started && _readyWorkerCount >= workers;
  }

  int get _readyWorkerCount => _slots
      .where((s) => s.state == _SlotState.ready || s.state == _SlotState.busy)
      .length;

  int get _busyWorkerCount =>
      _slots.where((s) => s.state == _SlotState.busy).length;

  /// Registers a top-level or static [hook] to run once in every worker isolate
  /// during startup (for example, pre-loading a Rust native library).
  ///
  /// Must be called before the pool starts.
  void onWorkerStart(WorkerInitializer hook, {Object? config}) {
    if (_started || _startCompleter != null) {
      throw StateError(
        'Cannot register onWorkerStart hook after Worker has started.',
      );
    }
    _validateTopLevelOrStatic(hook, paramName: 'hook');
    _startHooks.add(_StartHook(hook, config));
  }

  /// Eagerly starts the isolate pool and waits for all workers to report ready.
  ///
  /// Safe to call multiple times or concurrently.
  Future<void> start() async {
    if (_disposing || _disposed) {
      throw const WorkerShutdown();
    }
    if (workers == 0) {
      _started = true;
      return;
    }
    if (_started) {
      return;
    }
    if (_startCompleter != null) {
      return _startCompleter!.future;
    }

    final completer = Completer<void>();
    completer.future.ignore();
    _startCompleter = completer;

    try {
      for (var i = 0; i < workers; i++) {
        _slots.add(_WorkerSlot(i));
      }
      await Future.wait(_slots.map(_spawnSlot));
      _started = true;
      if (!completer.isCompleted) {
        completer.complete();
      }
    } catch (error, stackTrace) {
      _killAllSlots();
      _slots.clear();
      _idleSlots.clear();
      if (!completer.isCompleted) {
        completer.completeError(error, stackTrace);
      }
      rethrow;
    } finally {
      _startCompleter = null;
    }
  }

  /// Runs a top-level or static [task] with [input] on a worker isolate (or
  /// inline when [workers] is `0`).
  ///
  /// Automatically starts the pool on first call if [workers] `> 0` and
  /// [start] has not been called yet.
  Future<R> run<A, R>(
    FutureOr<R> Function(A input) task,
    A input, {
    String? name,
    Duration? timeout,
    bool idempotent = false,
  }) async {
    if (Zone.current[_inWorkerZoneKey] == true) {
      throw StateError(
        'Nested Worker.run() calls inside a worker isolate are forbidden.',
      );
    }
    if (_disposing || _disposed) {
      throw const WorkerShutdown();
    }

    final inferredName = _validateTopLevelOrStatic(task);
    final taskName = name ?? inferredName;
    final effectiveTimeout = timeout ?? config.taskTimeout;
    _totalSubmitted++;

    if (workers == 0) {
      return _runInline<A, R>(
        taskName: taskName,
        task: task,
        input: input,
        timeout: effectiveTimeout,
      );
    }

    if (!_started) {
      await start();
    }

    final result = await _enqueue(
      taskName: taskName,
      taskFn: task,
      input: input,
      estimatedBytes: _estimatePayloadBytes(input),
      timeout: effectiveTimeout,
      idempotent: idempotent,
    );
    return result as R;
  }

  /// Point-in-time metrics snapshot for observability and `/readyz`.
  WorkerMetricsSnapshot get metrics => WorkerMetricsSnapshot(
        workersConfigured: workers,
        workersReady: workers == 0 ? 0 : _readyWorkerCount,
        workersBusy: workers == 0 ? 0 : _busyWorkerCount,
        queueDepth: _queue.length,
        queuedBytes: _queuedBytes,
        totalSubmitted: _totalSubmitted,
        totalCompleted: _totalCompleted,
        totalRejected: _totalRejected,
        totalQueueTimeouts: _totalQueueTimeouts,
        totalTaskTimeouts: _totalTaskTimeouts,
        totalFailed: _totalFailed,
        totalRetries: _totalRetries,
        totalWorkerRestarts: _totalWorkerRestarts,
      );

  /// Gracefully drains in-flight tasks (up to [WorkerConfig.shutdownTimeout]),
  /// fails queued tasks with [WorkerShutdown], and kills all worker isolates.
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    if (_disposing) {
      await _drainCompleter?.future;
      return;
    }
    _disposing = true;

    while (_queue.isNotEmpty) {
      final task = _queue.removeFirst();
      _queuedBytes = max(0, _queuedBytes - task.estimatedBytes);
      task.queueTimer?.cancel();
      if (!task.completer.isCompleted) {
        task.completer.completeError(const WorkerShutdown());
      }
    }

    if (_busyWorkerCount > 0) {
      final drain = Completer<void>();
      _drainCompleter = drain;
      try {
        await drain.future.timeout(config.shutdownTimeout);
      } on TimeoutException {
        // Forcibly terminate remaining busy workers below.
      }
      _drainCompleter = null;
    }

    for (final slot in _slots) {
      slot.runTimer?.cancel();
      final active = slot.activeTask;
      if (active != null && !active.completer.isCompleted) {
        active.completer.completeError(const WorkerShutdown());
      }
      slot.activeTask = null;
      slot.sendPort?.send(const [_msgShutdown]);
    }

    _killAllSlots();
    _slots.clear();
    _idleSlots.clear();
    _disposing = false;
    _disposed = true;
    _started = false;
  }

  Future<R> _runInline<A, R>({
    required String taskName,
    required FutureOr<R> Function(A input) task,
    required A input,
    required Duration timeout,
  }) async {
    try {
      final value = await Future<R>.sync(() => task(input)).timeout(timeout);
      _totalCompleted++;
      return value;
    } on TimeoutException {
      _totalTaskTimeouts++;
      throw WorkerTimeout('Task "$taskName" exceeded $timeout.');
    } on WorkerException {
      rethrow;
    } catch (error) {
      _totalFailed++;
      throw TaskFailed(
        errorType: error.runtimeType.toString(),
        message: error.toString(),
      );
    }
  }

  Future<Object?> _enqueue({
    required String taskName,
    required Function taskFn,
    required Object? input,
    required int estimatedBytes,
    required Duration timeout,
    required bool idempotent,
  }) {
    final canDispatch = _idleSlots.isNotEmpty;
    if (!canDispatch) {
      final exceedsCount = _queue.length >= config.maxQueue;
      final exceedsBytes = config.maxQueuedBytes > 0 &&
          _queuedBytes + estimatedBytes > config.maxQueuedBytes;
      if (exceedsCount || exceedsBytes) {
        _totalRejected++;
        return Future<Object?>.error(
          const WorkerOverloaded('Worker queue is full. Please retry later.'),
        );
      }
    }

    final task = _QueuedTask(
      id: ++_taskSeq,
      taskName: taskName,
      taskFn: taskFn,
      input: input,
      estimatedBytes: estimatedBytes,
      timeout: timeout,
      idempotent: idempotent,
    );

    if (canDispatch) {
      _dispatch(_idleSlots.removeFirst(), task);
    } else {
      _queue.addLast(task);
      _queuedBytes += estimatedBytes;
      task.queueTimer = Timer(config.queueTimeout, () {
        if (task.completer.isCompleted) {
          return;
        }
        if (_queue.remove(task)) {
          _queuedBytes = max(0, _queuedBytes - task.estimatedBytes);
          _totalQueueTimeouts++;
          task.completer.completeError(
            const WorkerOverloaded('Timed out waiting in worker queue.'),
          );
        }
      });
    }

    return task.completer.future;
  }

  void _dispatch(_WorkerSlot slot, _QueuedTask task) {
    task.queueTimer?.cancel();
    task.queueTimer = null;
    slot.state = _SlotState.busy;
    slot.activeTask = task;

    slot.sendPort!.send(<Object?>[
      _msgRun,
      task.id,
      task.taskFn,
      _packForIsolate(task.input),
    ]);

    slot.runTimer?.cancel();
    slot.runTimer = Timer(task.timeout, () => _handleTimeout(slot, task));
  }

  void _dispatchNext() {
    while (_idleSlots.isNotEmpty && _queue.isNotEmpty && !_disposing) {
      final slot = _idleSlots.removeFirst();
      if (slot.state != _SlotState.ready || slot.sendPort == null) {
        continue;
      }
      final next = _queue.removeFirst();
      _queuedBytes = max(0, _queuedBytes - next.estimatedBytes);
      _dispatch(slot, next);
    }
  }

  void _handleTimeout(_WorkerSlot slot, _QueuedTask task) {
    if (!identical(slot.activeTask, task) || task.completer.isCompleted) {
      return;
    }
    slot.activeTask = null;
    slot.runTimer?.cancel();
    slot.runTimer = null;
    slot.state = _SlotState.tainted;
    _idleSlots.remove(slot);
    _totalTaskTimeouts++;
    task.completer.completeError(
      WorkerTimeout('Task "${task.taskName}" exceeded ${task.timeout}.'),
    );
    _checkDrained();
    unawaited(_killAndRespawn(slot));
  }

  void _handleSlotExit(_WorkerSlot slot) {
    if (_disposing || _disposed || slot.state == _SlotState.tainted) {
      return;
    }
    final task = slot.activeTask;
    slot.activeTask = null;
    slot.runTimer?.cancel();
    slot.runTimer = null;
    slot.state = _SlotState.dead;
    _idleSlots.remove(slot);

    if (task != null && !task.completer.isCompleted) {
      if (task.idempotent && !task.retried && !_disposing) {
        task.retried = true;
        _totalRetries++;
        _queue.addFirst(task);
        _queuedBytes += task.estimatedBytes;
        _dispatchNext();
      } else {
        _totalFailed++;
        task.completer.completeError(const WorkerCrashed());
      }
    }

    _checkDrained();
    unawaited(_killAndRespawn(slot));
  }

  Future<void> _spawnSlot(_WorkerSlot slot) async {
    final controlPort = ReceivePort();
    final exitPort = ReceivePort();
    final errorPort = ReceivePort();
    final initCompleter = Completer<void>();

    slot.controlPort = controlPort;
    slot.exitPort = exitPort;
    slot.errorPort = errorPort;
    slot.state = _SlotState.starting;

    controlPort.listen((dynamic raw) {
      if (raw is! List || raw.isEmpty) {
        return;
      }
      final tag = raw[0] as String;
      switch (tag) {
        case _msgReady:
          slot.sendPort = raw[1] as SendPort;
          slot.state = _SlotState.ready;
          slot.restarts = 0;
          if (!initCompleter.isCompleted) {
            initCompleter.complete();
          }
          if (!_disposing) {
            _idleSlots.addLast(slot);
            _dispatchNext();
          }
        case _msgInitError:
          final err = raw[1] as String? ?? 'Worker initialization failed';
          if (!initCompleter.isCompleted) {
            initCompleter.completeError(StateError(err));
          }
        case _msgResult:
          final taskId = raw[1] as int;
          final task = slot.activeTask;
          if (task == null || task.id != taskId) {
            return;
          }
          _finishTask(
            slot,
            task,
            value: _unpackFromIsolate(raw[2]),
          );
        case _msgError:
          final taskId = raw[1] as int;
          final task = slot.activeTask;
          if (task == null || task.id != taskId) {
            return;
          }
          _finishTask(
            slot,
            task,
            error: TaskFailed(
              errorType: raw[2] as String? ?? 'Object',
              message: raw[3] as String? ?? 'Task failed',
            ),
          );
      }
    });

    exitPort.listen((dynamic _) {
      if (!initCompleter.isCompleted) {
        initCompleter.completeError(const WorkerCrashed());
      } else {
        _handleSlotExit(slot);
      }
    });

    errorPort.listen((dynamic raw) {
      if (!initCompleter.isCompleted) {
        initCompleter.completeError(
          WorkerCrashed('Worker isolate error during startup: $raw'),
        );
      }
    });

    final hooksWire = _startHooks
        .map((h) => <Object?>[h.initializer, h.config])
        .toList(growable: false);

    slot.isolate = await Isolate.spawn(
      _workerIsolateMain,
      <Object?>[controlPort.sendPort, hooksWire],
      onExit: exitPort.sendPort,
      onError: errorPort.sendPort,
      debugName: 'skein-worker-${slot.index}',
      errorsAreFatal: true,
    );

    await initCompleter.future;
  }

  void _finishTask(
    _WorkerSlot slot,
    _QueuedTask task, {
    Object? value,
    TaskFailed? error,
  }) {
    slot.runTimer?.cancel();
    slot.runTimer = null;
    slot.activeTask = null;
    slot.state = _SlotState.ready;

    if (error != null) {
      _totalFailed++;
      if (!task.completer.isCompleted) {
        task.completer.completeError(error);
      }
    } else {
      _totalCompleted++;
      if (!task.completer.isCompleted) {
        task.completer.complete(value);
      }
    }

    if (!_disposing) {
      _idleSlots.addLast(slot);
      _dispatchNext();
    } else {
      _checkDrained();
    }
  }

  Future<void> _killAndRespawn(_WorkerSlot slot) async {
    _cleanupSlot(slot);
    if (_disposing || _disposed) {
      return;
    }
    if (slot.restarts >= config.maxRestarts) {
      slot.state = _SlotState.dead;
      return;
    }
    slot.restarts++;
    _totalWorkerRestarts++;
    final exponent = min(slot.restarts - 1, 10);
    final delayMs = min(
      config.restartBackoff.inMilliseconds * (1 << exponent),
      config.maxRestartBackoff.inMilliseconds,
    );
    if (delayMs > 0) {
      await Future<void>.delayed(Duration(milliseconds: delayMs));
    }
    if (_disposing || _disposed) {
      return;
    }
    try {
      await _spawnSlot(slot);
    } catch (_) {
      slot.state = _SlotState.dead;
    }
  }

  void _killAllSlots() {
    for (final slot in _slots) {
      _cleanupSlot(slot);
    }
  }

  void _cleanupSlot(_WorkerSlot slot) {
    slot.runTimer?.cancel();
    slot.runTimer = null;
    slot.sendPort = null;
    slot.isolate?.kill(priority: Isolate.immediate);
    slot.isolate = null;
    slot.controlPort?.close();
    slot.controlPort = null;
    slot.exitPort?.close();
    slot.exitPort = null;
    slot.errorPort?.close();
    slot.errorPort = null;
  }

  void _checkDrained() {
    if (_disposing && _busyWorkerCount == 0) {
      final completer = _drainCompleter;
      if (completer != null && !completer.isCompleted) {
        completer.complete();
      }
    }
  }
}

class _StartHook {
  const _StartHook(this.initializer, this.config);
  final WorkerInitializer initializer;
  final Object? config;
}

enum _SlotState { starting, ready, busy, tainted, dead }

class _WorkerSlot {
  _WorkerSlot(this.index);
  final int index;
  _SlotState state = _SlotState.starting;
  Isolate? isolate;
  SendPort? sendPort;
  ReceivePort? controlPort;
  ReceivePort? exitPort;
  ReceivePort? errorPort;
  _QueuedTask? activeTask;
  Timer? runTimer;
  int restarts = 0;
}

class _QueuedTask {
  _QueuedTask({
    required this.id,
    required this.taskName,
    required this.taskFn,
    required this.input,
    required this.estimatedBytes,
    required this.timeout,
    required this.idempotent,
  });

  final int id;
  final String taskName;
  final Function taskFn;
  final Object? input;
  final int estimatedBytes;
  final Duration timeout;
  final bool idempotent;
  Timer? queueTimer;
  bool retried = false;
  final Completer<Object?> completer = Completer<Object?>();
}
