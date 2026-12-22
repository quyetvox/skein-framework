import 'package:skein/skein.dart';

/// Base error for database-layer failures mapped safely for HTTP responses.
class PostgresException extends HttpException {
  /// Creates a [PostgresException].
  const PostgresException({
    required super.statusCode,
    required super.title,
    super.detail,
    this.sqlState,
  });

  /// Optional PostgreSQL SQLSTATE code (for example `23505` unique violation).
  final String? sqlState;
}

/// Thrown when all connections in [PostgresPool] are busy beyond
/// [PostgresPoolConfig.acquireTimeout]. Maps to `503 Service Unavailable`.
class PoolExhaustedException extends ServiceUnavailableException {
  /// Creates a [PoolExhaustedException].
  const PoolExhaustedException([
    super.detail = 'Database connection pool exhausted.',
  ]);
}

/// Thrown when a unique constraint (`23505`) is violated. Maps to `409`.
class UniqueConstraintException extends ConflictException {
  /// Creates a [UniqueConstraintException].
  const UniqueConstraintException([
    super.detail = 'Resource already exists.',
  ]);
}
