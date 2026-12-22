import 'package:skein/skein.dart';

/// Base error for MySQL-layer failures mapped safely for HTTP responses.
class MysqlException extends HttpException {
  /// Creates a [MysqlException].
  const MysqlException({
    required super.statusCode,
    required super.title,
    super.detail,
    this.errorCode,
    this.sqlState,
  });

  /// Optional MySQL numeric error code (for example `1062` duplicate entry).
  final int? errorCode;

  /// Optional SQLSTATE code (for example `23000` integrity constraint).
  final String? sqlState;
}

/// Thrown when all connections in [MysqlPool] are busy beyond
/// [MysqlPoolConfig.acquireTimeout]. Maps to `503 Service Unavailable`.
class MysqlPoolExhaustedException extends ServiceUnavailableException {
  /// Creates a [MysqlPoolExhaustedException].
  const MysqlPoolExhaustedException([
    super.detail = 'MySQL connection pool exhausted.',
  ]);
}

/// Thrown when a unique constraint (`1062` / SQLSTATE `23000`) is violated.
/// Maps to `409 Conflict`.
class MysqlUniqueConstraintException extends ConflictException {
  /// Creates a [MysqlUniqueConstraintException].
  const MysqlUniqueConstraintException([
    super.detail = 'Resource already exists.',
  ]);
}
