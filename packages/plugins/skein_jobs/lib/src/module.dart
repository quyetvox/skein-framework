import 'package:skein/skein.dart';

import 'models.dart';
import 'runner.dart';
import 'store.dart';

/// [SkeinModule] that registers a per-application [JobRunner], optionally
/// starts polling on boot, and drains gracefully on `SkeinApp.close()`.
class JobsModule extends SkeinModule {
  /// Creates a [JobsModule].
  ///
  /// Defaults to [InMemoryJobStore] for local development and tests; pass a
  /// durable [JobStore] adapter (for example PostgreSQL `SKIP LOCKED`) in
  /// production.
  JobsModule({
    JobStore? store,
    JobConfig? config,
    SkeinLogger? logger,
  })  : config = config ?? JobConfig(),
        runner = JobRunner(
          store: store ?? InMemoryJobStore(),
          config: config,
          logger: logger,
        );

  /// Module configuration.
  final JobConfig config;

  /// Per-application job runner owned by this module.
  final JobRunner runner;

  @override
  String get name => 'skein_jobs';

  @override
  void register(Container container) {
    container.registerSingleton<JobRunner>(runner);
  }

  @override
  void boot(SkeinApp app) {
    if (config.autoStart) {
      runner.start();
    }
  }

  @override
  Future<void> dispose() => runner.stop();
}
