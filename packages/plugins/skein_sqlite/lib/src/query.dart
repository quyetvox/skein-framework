import 'package:skein_query_builder/skein_query_builder.dart';

/// A parameterized SQLite SQL statement using positional `?` placeholders.
class SqliteQuery {
  /// Creates a parameterized [SqliteQuery].
  const SqliteQuery(
    this.sql, {
    this.parameters = const [],
  });

  /// Creates a [SqliteQuery] from a compiled [BuiltSql] statement.
  ///
  /// Throws [ArgumentError] if [built.dialect] is not [SqlDialect.sqlite].
  factory SqliteQuery.fromBuilt(BuiltSql built) {
    if (built.dialect != SqlDialect.sqlite) {
      throw ArgumentError.value(
        built.dialect,
        'built.dialect',
        'Expected SqlDialect.sqlite for SqliteQuery.',
      );
    }
    return SqliteQuery(built.sql, parameters: built.positionalParams);
  }

  /// Parameterized SQL text (for example `SELECT * FROM items WHERE id = ?`).
  final String sql;

  /// Positional query parameters bound in placeholder appearance order.
  final List<Object?> parameters;
}

/// Result returned by executing a [SqliteQuery].
class SqliteResult {
  /// Creates a [SqliteResult].
  const SqliteResult({
    this.rows = const [],
    this.affectedRows = 0,
    this.lastInsertId = 0,
  });

  /// Returned rows keyed by column name.
  final List<Map<String, Object?>> rows;

  /// Number of rows modified by an `INSERT`, `UPDATE`, or `DELETE`.
  final int affectedRows;

  /// Rowid produced by the most recent `INSERT`, or `0` if none.
  final int lastInsertId;
}
