import 'package:skein/skein.dart';

import 'config.dart';
import 'driver.dart';
import 'pool.dart';

/// Optional [SkeinModule] integrating [PostgresPool] with Skein's DI container,
/// readiness health checks, and graceful shutdown lifecycle.
class SkeinPostgresModule extends SkeinModule {
  /// Creates a [SkeinPostgresModule].
  SkeinPostgresModule({
    required this.config,
    required this.driver,
    this.healthCheckName = 'postgres',
  });

  /// Pool configuration.
  final PostgresPoolConfig config;

  /// Underlying driver implementation.
  final PostgresDriver driver;

  /// Name used when registering the readiness health check.
  final String healthCheckName;

  PostgresPool? _pool;

  @override
  String get name => 'skein_postgres';

  @override
  void register(Container container) {
    final pool = PostgresPool(config: config, driver: driver);
    _pool = pool;
    container.registerSingleton<PostgresPool>(pool);
  }

  @override
  void boot(SkeinApp app) {
    final pool = _pool;
    if (pool != null) {
      app.health.registerReadinessCheck(healthCheckName, pool.ping);
    }
  }

  @override
  Future<void> dispose() async {
    final pool = _pool;
    _pool = null;
    if (pool != null) {
      await pool.close();
    }
  }
}
