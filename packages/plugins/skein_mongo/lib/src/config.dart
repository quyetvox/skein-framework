/// Configuration for [SkeinMongoModule] and [MongoClient].
class MongoConfig {
  /// Creates a [MongoConfig] with explicit security and resource limits.
  ///
  /// Throws [ArgumentError] if any bound is invalid.
  MongoConfig({
    required this.host,
    this.port = 27017,
    required this.database,
    this.username,
    this.password,
    this.useTls = true,
    this.maxConnections = 10,
    this.commandTimeout = const Duration(seconds: 10),
    this.maxFilterDepth = 8,
    this.maxLimit = 1000,
    this.allowUnsafeOperators = false,
  }) {
    if (host.trim().isEmpty) {
      throw ArgumentError.value(host, 'host', 'Must not be empty.');
    }
    if (port < 1 || port > 65535) {
      throw ArgumentError.value(port, 'port', 'Must be in 1..65535.');
    }
    if (database.trim().isEmpty) {
      throw ArgumentError.value(database, 'database', 'Must not be empty.');
    }
    if (maxConnections < 1) {
      throw ArgumentError.value(
        maxConnections,
        'maxConnections',
        'Must be >= 1.',
      );
    }
    if (commandTimeout <= Duration.zero) {
      throw ArgumentError.value(
        commandTimeout,
        'commandTimeout',
        'Must be positive.',
      );
    }
    if (maxFilterDepth < 1) {
      throw ArgumentError.value(
        maxFilterDepth,
        'maxFilterDepth',
        'Must be >= 1.',
      );
    }
    if (maxLimit < 1) {
      throw ArgumentError.value(maxLimit, 'maxLimit', 'Must be >= 1.');
    }
  }

  /// Database hostname.
  final String host;

  /// Database TCP port.
  final int port;

  /// Logical database name.
  final String database;

  /// Optional username (never printed by [toString]).
  final String? username;

  /// Optional password (never printed by [toString]).
  final String? password;

  /// Whether TLS is required (default `true`).
  final bool useTls;

  /// Maximum concurrent connections advertised to the [MongoDriver].
  final int maxConnections;

  /// Per-command execution timeout.
  final Duration commandTimeout;

  /// Maximum nesting depth allowed in sanitized query filters.
  final int maxFilterDepth;

  /// Hard upper bound for `limit` in `findMany`.
  final int maxLimit;

  /// Allows dangerous server-side operators (`$where`, `$function`,
  /// `$accumulator`). Defaults to `false`.
  final bool allowUnsafeOperators;

  @override
  String toString() =>
      'MongoConfig(host: $host, port: $port, database: $database, '
      'useTls: $useTls, maxConnections: $maxConnections)';
}
