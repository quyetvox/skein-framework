import 'dialect.dart';

/// Immutable compiled SQL statement and bound parameters produced by a query
/// builder.
///
/// Safe to pass directly into database adapters (for example
/// `SqlQuery(built.sql, parameters: built.params)` for `skein_postgres`, or
/// `built.sql` + `built.positionalParams` for MySQL/SQLite drivers).
class BuiltSql {
  /// Creates a [BuiltSql].
  BuiltSql({
    required this.dialect,
    required this.sql,
    Map<String, Object?> params = const {},
    List<Object?> positionalParams = const [],
  })  : params = Map.unmodifiable(params),
        positionalParams = List.unmodifiable(positionalParams);

  /// Target dialect used to compile [sql].
  final SqlDialect dialect;

  /// Parameterized SQL string (never contains interpolated user values).
  final String sql;

  /// Named parameter map (`p0`, `p1`, ...) matching `@p0` placeholders in
  /// [SqlDialect.postgres] and ordered identically to [positionalParams].
  final Map<String, Object?> params;

  /// Bound parameter values in exact placeholder appearance order (used by
  /// `?` dialects such as MySQL and SQLite).
  final List<Object?> positionalParams;

  /// Returns a log-safe representation containing only SQL template and
  /// parameter count (never raw parameter values).
  @override
  String toString() =>
      'BuiltSql(${dialect.name}, params: ${positionalParams.length}, sql: $sql)';
}

/// Paginated query result envelope with validated bounds.
class PaginatedResult<T> {
  /// Creates a [PaginatedResult].
  ///
  /// Throws [ArgumentError] if [page] < 1, [perPage] < 1, or [total] < 0.
  PaginatedResult({
    required List<T> data,
    required this.total,
    required this.page,
    required this.perPage,
  }) : data = List.unmodifiable(data) {
    if (page < 1) {
      throw ArgumentError.value(page, 'page', 'Must be >= 1.');
    }
    if (perPage < 1) {
      throw ArgumentError.value(perPage, 'perPage', 'Must be >= 1.');
    }
    if (total < 0) {
      throw ArgumentError.value(total, 'total', 'Must be >= 0.');
    }
  }

  /// Items on the current page.
  final List<T> data;

  /// Total number of matching rows across all pages.
  final int total;

  /// Current 1-based page number.
  final int page;

  /// Requested page size.
  final int perPage;

  /// Total number of pages (`0` when [total] is `0`).
  int get lastPage => total == 0 ? 0 : (total + perPage - 1) ~/ perPage;

  /// Whether there is a next page after [page].
  bool get hasNextPage => page < lastPage;

  /// Whether there is a previous page before [page].
  bool get hasPreviousPage => page > 1;

  /// Converts this envelope to a JSON-encodable map.
  Map<String, Object?> toJson() => <String, Object?>{
        'data': data,
        'total': total,
        'page': page,
        'per_page': perPage,
        'last_page': lastPage,
      };
}
