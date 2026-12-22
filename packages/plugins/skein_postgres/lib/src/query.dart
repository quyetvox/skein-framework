import 'package:skein_query_builder/skein_query_builder.dart';

/// A parameterized SQL statement.
///
/// Always pass user input via [parameters] rather than string interpolation
/// to prevent SQL injection.
class SqlQuery {
  /// Creates a parameterized [SqlQuery].
  const SqlQuery(
    this.sql, {
    this.parameters = const {},
  });

  /// Creates a [SqlQuery] from a compiled [BuiltSql] statement.
  ///
  /// Throws [ArgumentError] if [built.dialect] is not [SqlDialect.postgres].
  factory SqlQuery.fromBuilt(BuiltSql built) {
    if (built.dialect != SqlDialect.postgres) {
      throw ArgumentError.value(
        built.dialect,
        'built.dialect',
        'Expected SqlDialect.postgres for SqlQuery.',
      );
    }
    return SqlQuery(built.sql, parameters: built.params);
  }

  /// Parameterized SQL text (for example `SELECT * FROM items WHERE id = @id`).
  final String sql;

  /// Named query parameters bound by the driver.
  final Map<String, Object?> parameters;
}

/// Result returned by executing a [SqlQuery].
class DbResult {
  /// Creates a [DbResult].
  const DbResult({
    this.rows = const [],
    this.affectedRows = 0,
  });

  /// Returned rows keyed by column name.
  final List<Map<String, Object?>> rows;

  /// Number of rows affected by an `INSERT`, `UPDATE`, or `DELETE`.
  final int affectedRows;
}
