import 'package:skein/skein.dart';

import 'config.dart';
import 'query.dart';

/// Port interface implemented by a SQLite driver adapter (such as
/// `Sqlite3CliDriver` or a `package:sqlite3` FFI adapter).
abstract interface class SqliteDriver {
  /// Opens a SQLite connection configured by [config].
  Future<SqliteConnection> open(SqliteConfig config);
}

/// Connection returned by a [SqliteDriver].
abstract interface class SqliteConnection {
  /// Executes a parameterized [query].
  Future<SqliteResult> execute(
    SqliteQuery query, {
    CancellationToken? cancellationToken,
  });

  /// Executes a sequence of [queries] atomically inside a single transaction.
  Future<List<SqliteResult>> transaction(
    List<SqliteQuery> queries, {
    CancellationToken? cancellationToken,
  });

  /// Releases underlying resources.
  Future<void> close();
}
