import 'package:skein/skein.dart';

import 'config.dart';
import 'driver.dart';
import 'pool.dart';

/// Optional [SkeinModule] integrating [MysqlPool] with Skein's DI container,
/// readiness health checks, and graceful shutdown lifecycle.
class SkeinMysqlModule extends SkeinModule {
  /// Creates a [SkeinMysqlModule].
  SkeinMysqlModule({
    required this.config,
    required this.driver,
    this.healthCheckName = 'mysql',
  });

  /// Pool configuration.
  final MysqlPoolConfig config;

  /// Underlying driver implementation.
  final MysqlDriver driver;

  /// Name used when registering the readiness health check.
  final String healthCheckName;

  MysqlPool? _pool;

  @override
  String get name => 'skein_mysql';

  @override
  void register(Container container) {
    final pool = MysqlPool(config: config, driver: driver);
    _pool = pool;
    container.registerSingleton<MysqlPool>(pool);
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
