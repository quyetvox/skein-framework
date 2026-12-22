import 'package:skein/skein.dart';

import 'client.dart';
import 'config.dart';
import 'driver.dart';

/// Skein module that registers a scoped [MongoClient] singleton, wires a
/// readiness health check, and closes the connection on shutdown.
class SkeinMongoModule extends SkeinModule {
  /// Creates a [SkeinMongoModule] backed by [config] and [driver].
  SkeinMongoModule({
    required this.config,
    required MongoDriver driver,
    this.healthCheckName = 'mongo',
  }) : _driver = driver;

  /// MongoDB configuration.
  final MongoConfig config;

  /// Name used for the readiness probe check.
  final String healthCheckName;

  final MongoDriver _driver;
  MongoClient? _client;

  @override
  String get name => 'skein_mongo';

  @override
  void register(Container container) {
    final client = MongoClient(config: config, driver: _driver);
    _client = client;
    container.registerSingleton<MongoClient>(client);
  }

  @override
  void boot(SkeinApp app) {
    final client = _client;
    if (client != null) {
      app.health.registerReadinessCheck(healthCheckName, client.ping);
    }
  }

  @override
  Future<void> dispose() async {
    final client = _client;
    _client = null;
    await client?.close();
  }
}
