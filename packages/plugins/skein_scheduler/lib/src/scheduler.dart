import 'dart:async';

import 'package:skein/skein.dart';

import 'lock.dart';
import 'schedule.dart';

/// Callback executed for a scheduled job.
typedef ScheduledTask = FutureOr<void> Function(
  CancellationToken cancellationToken,
);

class _ScheduledEntry {
  _ScheduledEntry({
    required this.name,
    required this.task,
    required this.preventOverlap,
    required this.lockTtl,
    this.interval,
    this.cron,
  });

  final String name;
  final ScheduledTask task;
  final bool preventOverlap;
  final Duration lockTtl;
  final Duration? interval;
  final CronSchedule? cron;

  Timer? timer;
  bool active = false;
}

/// UTC-first recurring task scheduler with overlap prevention, optional
/// distributed [SchedulerLock], and graceful shutdown.
///
/// Every [SkeinApp] owns its own [Scheduler] instance; no process-global state
/// is shared.
class Scheduler {
  /// Creates a [Scheduler].
  Scheduler({
    SchedulerLock? lock,
    SkeinLogger? logger,
    this.shutdownTimeout = const Duration(seconds: 5),
    this.autoStart = true,
    DateTime Function()? clock,
  })  : lock = lock ?? const NoopSchedulerLock(),
        _logger = logger ?? const NoopLogger(),
        _clock = clock ?? _defaultClock {
    if (shutdownTimeout < Duration.zero) {
      throw ArgumentError.value(
        shutdownTimeout,
        'shutdownTimeout',
        'Must not be negative.',
      );
    }
  }

  static DateTime _defaultClock() => DateTime.now().toUtc();

  /// Lock used to avoid duplicate runs across multiple replicas.
  final SchedulerLock lock;

  /// Maximum time [stop] waits for currently executing tasks to complete.
  final Duration shutdownTimeout;

  /// Whether [SchedulerModule.boot] starts scheduling automatically.
  final bool autoStart;

  final SkeinLogger _logger;
  final DateTime Function() _clock;
  final Map<String, _ScheduledEntry> _entries = <String, _ScheduledEntry>{};
  final Set<Future<void>> _inFlight = <Future<void>>{};
  final CancellationTokenSource _shutdownCancel = CancellationTokenSource();

  bool _running = false;

  /// Whether the scheduler is currently active.
  bool get isRunning => _running;

  /// Number of scheduled job definitions registered.
  int get jobCount => _entries.length;

  /// Number of scheduled executions currently in flight.
  int get inFlightCount => _inFlight.length;

  /// Registers a job running every [interval].
  void addInterval(
    String name,
    Duration interval,
    ScheduledTask task, {
    bool preventOverlap = true,
    Duration? lockTtl,
  }) {
    if (interval <= Duration.zero) {
      throw ArgumentError.value(interval, 'interval', 'Must be positive.');
    }
    _registerEntry(
      _ScheduledEntry(
        name: name,
        task: task,
        interval: interval,
        preventOverlap: preventOverlap,
        lockTtl: lockTtl ?? const Duration(minutes: 1),
      ),
    );
  }

  /// Registers a job triggered by a 5-field UTC cron [expression].
  void addCron(
    String name,
    String expression,
    ScheduledTask task, {
    bool preventOverlap = true,
    Duration? lockTtl,
  }) {
    final cron = CronSchedule.parse(expression);
    _registerEntry(
      _ScheduledEntry(
        name: name,
        task: task,
        cron: cron,
        preventOverlap: preventOverlap,
        lockTtl: lockTtl ?? const Duration(minutes: 1),
      ),
    );
  }

  void _registerEntry(_ScheduledEntry entry) {
    if (entry.name.trim().isEmpty) {
      throw ArgumentError.value(entry.name, 'name', 'Must not be empty.');
    }
    if (_entries.containsKey(entry.name)) {
      throw ArgumentError.value(
        entry.name,
        'name',
        'Duplicate scheduled job name: "${entry.name}".',
      );
    }
    if (entry.lockTtl <= Duration.zero) {
      throw ArgumentError.value(entry.lockTtl, 'lockTtl', 'Must be positive.');
    }
    _entries[entry.name] = entry;
    if (_running) {
      _scheduleNext(entry);
    }
  }

  /// Starts all registered schedules.
  void start() {
    if (_running) {
      return;
    }
    _running = true;
    for (final entry in _entries.values) {
      _scheduleNext(entry);
    }
  }

  /// Triggers a named job immediately, respecting `preventOverlap` and
  /// [SchedulerLock].
  ///
  /// Returns `true` if the job actually executed, or `false` if skipped due to
  /// overlap or lock contention.
  Future<bool> runNow(String name) async {
    final entry = _entries[name];
    if (entry == null) {
      throw ArgumentError.value(name, 'name', 'Unknown scheduled job.');
    }
    return _trigger(entry);
  }

  /// Cancels all timers and waits for in-flight executions up to
  /// [shutdownTimeout].
  Future<void> stop() async {
    _running = false;
    for (final entry in _entries.values) {
      entry.timer?.cancel();
      entry.timer = null;
    }
    if (_inFlight.isEmpty) {
      return;
    }
    try {
      await Future.wait(List<Future<void>>.of(_inFlight))
          .timeout(shutdownTimeout);
    } on TimeoutException {
      _shutdownCancel.cancel(CancellationReason.serverShutdown);
    }
  }

  void _scheduleNext(_ScheduledEntry entry) {
    if (!_running) {
      return;
    }
    entry.timer?.cancel();

    Duration delay;
    if (entry.interval != null) {
      delay = entry.interval!;
    } else {
      final now = _clock().toUtc();
      final next = entry.cron!.nextAfter(now);
      delay = next.difference(now);
      if (delay <= Duration.zero) {
        delay = const Duration(milliseconds: 50);
      }
    }

    entry.timer = Timer(delay, () async {
      if (!_running) {
        return;
      }
      unawaited(_trigger(entry));
      if (_running) {
        _scheduleNext(entry);
      }
    });
  }

  Future<bool> _trigger(_ScheduledEntry entry) async {
    if (entry.preventOverlap && entry.active) {
      return false;
    }

    final acquired = await lock.tryAcquire(entry.name, entry.lockTtl);
    if (!acquired) {
      return false;
    }

    entry.active = true;
    late final Future<void> runFuture;
    runFuture = () async {
      try {
        await entry.task(_shutdownCancel.token);
      } catch (error, stackTrace) {
        _logger.log(
          LogRecord(
            level: LogLevel.error,
            message: 'Scheduled job failed.',
            fields: {'job': entry.name},
            error: error,
            stackTrace: stackTrace,
          ),
        );
      } finally {
        entry.active = false;
        await lock.release(entry.name);
      }
    }();

    _inFlight.add(runFuture);
    runFuture.whenComplete(() => _inFlight.remove(runFuture));
    await runFuture;
    return true;
  }
}
