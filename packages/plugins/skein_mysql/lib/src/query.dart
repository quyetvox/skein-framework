import 'package:skein_query_builder/skein_query_builder.dart';

/// A parameterized MySQL/MariaDB SQL statement using positional `?`
/// placeholders.
///
/// Always pass user input via [parameters] rather than string interpolation
/// to prevent SQL injection. Compatible directly with `skein_query_builder`'s
/// `BuiltSql.sql` and `BuiltSql.positionalParams`.
class MysqlQuery {
  /// Creates a parameterized [MysqlQuery].
  const MysqlQuery(
    this.sql, {
    this.parameters = const [],
  });

  /// Creates a [MysqlQuery] from a compiled [BuiltSql] statement.
  ///
  /// Throws [ArgumentError] if [built.dialect] is not [SqlDialect.mysql].
  factory MysqlQuery.fromBuilt(BuiltSql built) {
    if (built.dialect != SqlDialect.mysql) {
      throw ArgumentError.value(
        built.dialect,
        'built.dialect',
        'Expected SqlDialect.mysql for MysqlQuery.',
      );
    }
    return MysqlQuery(built.sql, parameters: built.positionalParams);
  }

  /// Parameterized SQL text (for example `SELECT * FROM items WHERE id = ?`).
  final String sql;

  /// Positional query parameters bound by the driver in appearance order.
  final List<Object?> parameters;
}

/// Result returned by executing a [MysqlQuery].
class MysqlResult {
  /// Creates a [MysqlResult].
  const MysqlResult({
    this.rows = const [],
    this.affectedRows = 0,
    this.lastInsertId = 0,
  });

  /// Returned rows keyed by column name.
  final List<Map<String, Object?>> rows;

  /// Number of rows affected by an `INSERT`, `UPDATE`, or `DELETE`.
  final int affectedRows;

  /// Auto-increment ID produced by an `INSERT`, or `0` if none.
  final int lastInsertId;
}
