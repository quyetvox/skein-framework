import 'dart:async';

import 'package:skein/skein.dart';

import 'config.dart';
import 'query.dart';

/// Narrow single-connection contract implemented by a PostgreSQL driver adapter
/// (for example `package:postgres` or an in-memory test driver).
abstract class PostgresConnection {
  /// Executes a parameterized [query] on this connection.
  ///
  /// Drivers should respect [cancellationToken] where supported and document
  /// whether cancellation aborts the query on the server or only stops awaiting.
  Future<DbResult> execute(
    SqlQuery query, {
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

/// Factory creating physical [PostgresConnection] instances for [PostgresPool].
abstract class PostgresDriver {
  /// Opens a new connection using [config].
  Future<PostgresConnection> open(PostgresPoolConfig config);
}
