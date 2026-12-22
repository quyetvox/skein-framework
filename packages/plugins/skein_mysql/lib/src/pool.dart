import 'dart:async';
import 'dart:collection';

import 'package:skein/skein.dart';
import 'package:skein_query_builder/skein_query_builder.dart';

import 'config.dart';
import 'driver.dart';
import 'errors.dart';
import 'query.dart';

/// Transaction handle bound to a single [MysqlConnection] for connection
/// affinity.
class MysqlTransaction {
  MysqlTransaction._(this._connection, this._defaultTimeout);

  final MysqlConnection _connection;
  final Duration _defaultTimeout;

  /// Executes a parameterized [query] inside this transaction.
  Future<MysqlResult> execute(
    MysqlQuery query, {
    CancellationToken? cancellationToken,
    Duration? timeout,
  }) {
    cancellationToken?.throwIfCancelled();
    return _connection.execute(
      query,
      cancellationToken: cancellationToken,
      timeout: timeout ?? _defaultTimeout,
    );
  }

  /// Executes a compiled [BuiltSql] statement (`SqlDialect.mysql`) inside this
  /// transaction.
  Future<MysqlResult> executeBuilt(
    BuiltSql built, {
    CancellationToken? cancellationToken,
    Duration? timeout,
  }) {
    return execute(
      MysqlQuery.fromBuilt(built),
      cancellationToken: cancellationToken,
      timeout: timeout,
    );
  }
}

/// Bounded MySQL/MariaDB connection pool with acquire timeout, cancellation
/// checks, explicit transaction rollback guarantees, and readiness ping.
class MysqlPool {
  /// Creates a [MysqlPool] backed by [driver] and [config].
  MysqlPool({
    required this.config,
    required MysqlDriver driver,
  }) : _driver = driver;

  /// Pool configuration.
  final MysqlPoolConfig config;

  final MysqlDriver _driver;
  final Queue<MysqlConnection> _idle = Queue<MysqlConnection>();
  final Queue<Completer<MysqlConnection>> _waiters =
      Queue<Completer<MysqlConnection>>();

  int _totalOpen = 0;
  int _inUse = 0;
  bool _closed = false;

  /// Total connections currently open (idle + in use).
  int get openConnections => _totalOpen;

  /// Number of connections currently checked out.
  int get inUseConnections => _inUse;

  /// Number of idle connections ready in the pool.
  int get idleConnections => _idle.length;

  /// Executes a single parameterized [query] on a pooled connection.
  Future<MysqlResult> execute(
    MysqlQuery query, {
    CancellationToken? cancellationToken,
    Duration? timeout,
  }) {
    return withConnection(
      (conn) => conn.execute(
        query,
        cancellationToken: cancellationToken,
        timeout: timeout ?? config.queryTimeout,
      ),
      cancellationToken: cancellationToken,
    );
  }

  /// Executes a compiled [BuiltSql] statement (`SqlDialect.mysql`) on a pooled
  /// connection.
  Future<MysqlResult> executeBuilt(
    BuiltSql built, {
    CancellationToken? cancellationToken,
    Duration? timeout,
  }) {
    return execute(
      MysqlQuery.fromBuilt(built),
      cancellationToken: cancellationToken,
      timeout: timeout,
    );
  }

  /// Runs [action] inside an explicit database transaction on a single
  /// connection. Automatically commits on success and rolls back if [action]
  /// throws or is cancelled.
  Future<T> transaction<T>(
    Future<T> Function(MysqlTransaction tx) action, {
    CancellationToken? cancellationToken,
  }) {
    return withConnection<T>(
      (conn) async {
        cancellationToken?.throwIfCancelled();
        await conn.begin();
        try {
          final tx = MysqlTransaction._(conn, config.queryTimeout);
          final result = await action(tx);
          cancellationToken?.throwIfCancelled();
          await conn.commit();
          return result;
        } catch (_) {
          try {
            await conn.rollback();
          } catch (_) {
            // Preserve the original failure while attempting cleanup.
          }
          rethrow;
        }
      },
      cancellationToken: cancellationToken,
    );
  }

  /// Acquires a connection from the pool, runs [action], and releases it back.
  Future<T> withConnection<T>(
    Future<T> Function(MysqlConnection connection) action, {
    CancellationToken? cancellationToken,
  }) async {
    final conn = await _acquire(cancellationToken: cancellationToken);
    try {
      return await action(conn);
    } finally {
      _release(conn);
    }
  }

  /// Checks database connectivity for readiness probes (`SELECT 1`).
  Future<HealthCheckResult> ping(CancellationToken token) async {
    if (_closed) {
      return const HealthCheckResult.failed('MySQL pool is closed.');
    }
    try {
      await execute(
        const MysqlQuery('SELECT 1'),
        cancellationToken: token,
        timeout: const Duration(seconds: 2),
      );
      return const HealthCheckResult.ok('connected');
    } catch (e) {
      return HealthCheckResult.failed(e.toString());
    }
  }

  /// Closes all idle connections and rejects further checkouts.
  Future<void> close() async {
    _closed = true;
    while (_waiters.isNotEmpty) {
      final waiter = _waiters.removeFirst();
      if (!waiter.isCompleted) {
        waiter.completeError(
          const MysqlPoolExhaustedException('MySQL pool closed.'),
        );
      }
    }
    while (_idle.isNotEmpty) {
      final conn = _idle.removeFirst();
      _totalOpen--;
      await conn.close();
    }
  }

  Future<MysqlConnection> _acquire({
    CancellationToken? cancellationToken,
  }) async {
    if (_closed) {
      throw const MysqlPoolExhaustedException('MySQL pool closed.');
    }
    cancellationToken?.throwIfCancelled();

    if (_idle.isNotEmpty) {
      _inUse++;
      return _idle.removeFirst();
    }

    if (_totalOpen < config.maxConnections) {
      _totalOpen++;
      _inUse++;
      try {
        return await _driver.open(config);
      } catch (_) {
        _totalOpen--;
        _inUse--;
        rethrow;
      }
    }

    final waiter = Completer<MysqlConnection>();
    _waiters.addLast(waiter);

    final cancelUnsub = cancellationToken?.onCancel((reason) {
      if (!waiter.isCompleted) {
        _waiters.remove(waiter);
        waiter.completeError(OperationCancelledException(reason));
      }
    });

    try {
      return await waiter.future.timeout(
        config.acquireTimeout,
        onTimeout: () {
          _waiters.remove(waiter);
          throw const MysqlPoolExhaustedException();
        },
      );
    } finally {
      cancelUnsub?.call();
    }
  }

  void _release(MysqlConnection conn) {
    if (_closed) {
      _inUse--;
      _totalOpen--;
      unawaited(conn.close());
      return;
    }

    while (_waiters.isNotEmpty) {
      final waiter = _waiters.removeFirst();
      if (!waiter.isCompleted) {
        waiter.complete(conn);
        return;
      }
    }

    _inUse--;
    _idle.addLast(conn);
  }
}
