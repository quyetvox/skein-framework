import 'dart:async';

import 'package:skein/skein.dart';

import 'config.dart';
import 'query.dart';

/// Narrow single-connection contract implemented by a MySQL/MariaDB driver
/// adapter (for example `package:mysql_dart` or an in-memory test driver).
abstract class MysqlConnection {
  /// Executes a parameterized [query] on this connection.
  Future<MysqlResult> execute(
    MysqlQuery query, {
    CancellationToken? cancellationToken,
    Duration? timeout,
  });

  /// Begins a database transaction on this connection.
  Future<void> begin();

  /// Commits the active database transaction on this connection.
  Future<void> commit();

  /// Rolls back the active database transaction on this connection.
  Future<void> rollback();

  /// Closes this connection and releases underlying sockets.
  Future<void> close();
}

/// Factory creating physical [MysqlConnection] instances for [MysqlPool].
abstract class MysqlDriver {
  /// Opens a new connection using [config].
  Future<MysqlConnection> open(MysqlPoolConfig config);
}
