import 'package:skein/skein.dart';

/// Configuration for a [PostgresPool].
///
/// Pool sizing should obey:
/// `replicas * maxConnections + admin/worker connections < DB max_connections`.
class PostgresPoolConfig {
  /// Creates a [PostgresPoolConfig].
  PostgresPoolConfig({
    required this.host,
    this.port = 5432,
    required this.database,
    required this.username,
    required this.password,
    this.maxConnections = 10,
    this.acquireTimeout = const Duration(seconds: 5),
    this.queryTimeout = const Duration(seconds: 15),
    this.useSsl = true,
  }) {
    if (maxConnections < 1) {
      throw ArgumentError.value(
        maxConnections,
        'maxConnections',
        'must be at least 1',
      );
    }
    if (port < 1 || port > 65535) {
      throw ArgumentError.value(port, 'port', 'must be between 1 and 65535');
    }
  }

  /// Loads and validates [PostgresPoolConfig] from [EnvConfig].
  factory PostgresPoolConfig.fromEnv(EnvConfig env) {
    final host = env.requireString('PGHOST');
    final port =
        env.optionalInt('PGPORT', defaultValue: 5432, min: 1, max: 65535);
    final database = env.requireString('PGDATABASE');
    final username = env.requireString('PGUSER');
    final password = env.requireString('PGPASSWORD');
    final maxConnections =
        env.optionalInt('PG_POOL_MAX', defaultValue: 10, min: 1, max: 200);
    final acquireTimeout = env.optionalDurationSeconds(
      'PG_ACQUIRE_TIMEOUT_SECONDS',
      defaultValue: const Duration(seconds: 5),
    );
    final queryTimeout = env.optionalDurationSeconds(
      'PG_QUERY_TIMEOUT_SECONDS',
      defaultValue: const Duration(seconds: 15),
    );
    final useSsl = env.optionalBool('PGSSL', defaultValue: true);
    env.throwIfInvalid();

    return PostgresPoolConfig(
      host: host,
      port: port,
      database: database,
      username: username,
      password: password,
      maxConnections: maxConnections,
      acquireTimeout: acquireTimeout,
      queryTimeout: queryTimeout,
      useSsl: useSsl,
    );
  }

  /// Database host.
  final String host;

  /// Database TCP port.
  final int port;

  /// Target database name.
  final String database;

  /// Database username.
  final String username;

  /// Database password (never logged).
  final String password;

  /// Maximum concurrent connections maintained by this replica's pool.
  final int maxConnections;

  /// Maximum wait time when all pool connections are busy.
  final Duration acquireTimeout;

  /// Default per-query timeout.
  final Duration queryTimeout;

  /// Whether TLS/SSL is required for database connections.
  final bool useSsl;
}
