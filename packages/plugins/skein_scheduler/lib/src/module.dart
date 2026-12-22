import 'package:skein/skein.dart';

import 'lock.dart';
import 'scheduler.dart';

/// [SkeinModule] that registers a per-application [Scheduler], optionally
/// starts it on boot, and stops it gracefully on `SkeinApp.close()`.
class SchedulerModule extends SkeinModule {
  /// Creates a [SchedulerModule].
  SchedulerModule({
    Scheduler? scheduler,
    SchedulerLock? lock,
    SkeinLogger? logger,
    Duration shutdownTimeout = const Duration(seconds: 5),
    bool autoStart = true,
  }) : scheduler = scheduler ??
            Scheduler(
              lock: lock,
              logger: logger,
              shutdownTimeout: shutdownTimeout,
              autoStart: autoStart,
            );

  /// Per-application scheduler owned by this module.
  final Scheduler scheduler;

  @override
  String get name => 'skein_scheduler';

  @override
  void register(Container container) {
    container.registerSingleton<Scheduler>(scheduler);
  }

  @override
  void boot(SkeinApp app) {
    if (scheduler.autoStart) {
      scheduler.start();
    }
  }

  @override
  Future<void> dispose() => scheduler.stop();
}
