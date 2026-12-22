import 'package:skein/skein.dart';
import 'package:skein_query_builder/skein_query_builder.dart';

import 'config.dart';
import 'driver.dart';
import 'query.dart';

/// High-level SQLite database handle backed by a [SqliteDriver].
class SqliteDatabase {
  /// Creates a [SqliteDatabase].
  SqliteDatabase({
    required this.config,
    required SqliteDriver driver,
  }) : _driver = driver;

  /// Database configuration.
  final SqliteConfig config;

  final SqliteDriver _driver;
  SqliteConnection? _connection;
  Future<SqliteConnection>? _opening;
  bool _closed = false;

  Future<SqliteConnection> _ensureConnection() async {
    if (_closed) {
      throw StateError('SqliteDatabase is closed.');
    }
    final existing = _connection;
    if (existing != null) return existing;
    final inFlight = _opening;
    if (inFlight != null) return inFlight;

    final future = _driver.open(config);
    _opening = future;
    try {
      final conn = await future;
      if (_closed) {
        await conn.close();
        throw StateError('SqliteDatabase is closed.');
      }
      _connection = conn;
      return conn;
    } finally {
      _opening = null;
    }
  }

  /// Executes a parameterized [query].
  Future<SqliteResult> execute(
    SqliteQuery query, {
    CancellationToken? cancellationToken,
  }) async {
    cancellationToken?.throwIfCancelled();
    final conn = await _ensureConnection();
    return conn.execute(query, cancellationToken: cancellationToken);
  }

  /// Executes a compiled [BuiltSql] statement (`SqlDialect.sqlite`).
  Future<SqliteResult> executeBuilt(
    BuiltSql built, {
    CancellationToken? cancellationToken,
  }) {
    return execute(
      SqliteQuery.fromBuilt(built),
      cancellationToken: cancellationToken,
    );
  }

  /// Runs a batch of [queries] atomically in a single SQLite transaction.
  Future<List<SqliteResult>> transaction(
    List<SqliteQuery> queries, {
    CancellationToken? cancellationToken,
  }) async {
    cancellationToken?.throwIfCancelled();
    final conn = await _ensureConnection();
    return conn.transaction(queries, cancellationToken: cancellationToken);
  }

  /// Checks database availability for readiness probes (`SELECT 1`).
  Future<HealthCheckResult> ping(CancellationToken token) async {
    if (_closed) {
      return const HealthCheckResult.failed('SQLite database is closed.');
    }
    try {
      await execute(const SqliteQuery('SELECT 1 AS ok'),
          cancellationToken: token);
      return const HealthCheckResult.ok('connected');
    } catch (e) {
      return HealthCheckResult.failed(e.toString());
    }
  }

  /// Closes the underlying connection.
  Future<void> close() async {
    _closed = true;
    final conn = _connection;
    _connection = null;
    await conn?.close();
  }
}
