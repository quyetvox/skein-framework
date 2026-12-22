import 'built_sql.dart';
import 'dialect.dart';
import 'validation.dart';

/// SQL join type.
enum JoinType { inner, left, right, full }

enum _QueryKind { select, insert, insertMany, update, delete }

/// Local per-compilation parameter counter (zero global mutable state).
class _ParamCompiler {
  _ParamCompiler(this.dialect);

  final SqlDialect dialect;
  final Map<String, Object?> named = {};
  final List<Object?> positional = [];
  int _counter = 0;

  String bind(Object? value) {
    final name = 'p${_counter++}';
    named[name] = value;
    positional.add(value);
    return dialect.placeholder(name);
  }
}

sealed class _Predicate {
  const _Predicate();
  String compile(_ParamCompiler compiler);
}

final class _ComparisonPredicate extends _Predicate {
  const _ComparisonPredicate(this.field, this.operator, this.value);

  final String field;
  final String operator;
  final Object? value;

  @override
  String compile(_ParamCompiler compiler) {
    final col = compiler.dialect.quoteIdentifier(field);
    if (value == null) {
      if (operator == '=') {
        return '$col IS NULL';
      }
      if (operator == '!=' || operator == '<>') {
        return '$col IS NOT NULL';
      }
    }
    return '$col $operator ${compiler.bind(value)}';
  }
}

final class _NullPredicate extends _Predicate {
  const _NullPredicate(this.field, {required this.negated});

  final String field;
  final bool negated;

  @override
  String compile(_ParamCompiler compiler) {
    final col = compiler.dialect.quoteIdentifier(field);
    return negated ? '$col IS NOT NULL' : '$col IS NULL';
  }
}

final class _InPredicate extends _Predicate {
  const _InPredicate(this.field, this.values, {required this.negated});

  final String field;
  final List<Object?> values;
  final bool negated;

  @override
  String compile(_ParamCompiler compiler) {
    if (values.isEmpty) {
      // Empty IN must match zero rows (never silently drop the filter).
      // Empty NOT IN excludes nothing, so it always matches.
      return negated ? '1 = 1' : '1 = 0';
    }
    final col = compiler.dialect.quoteIdentifier(field);
    final placeholders = values.map(compiler.bind).join(', ');
    final keyword = negated ? 'NOT IN' : 'IN';
    return '$col $keyword ($placeholders)';
  }
}

final class _BetweenPredicate extends _Predicate {
  const _BetweenPredicate(this.field, this.min, this.max);

  final String field;
  final Object? min;
  final Object? max;

  @override
  String compile(_ParamCompiler compiler) {
    final col = compiler.dialect.quoteIdentifier(field);
    final minPh = compiler.bind(min);
    final maxPh = compiler.bind(max);
    return '$col BETWEEN $minPh AND $maxPh';
  }
}

final class _GroupPredicate extends _Predicate {
  const _GroupPredicate(this.predicates, {required this.useOr});

  final List<_Predicate> predicates;
  final bool useOr;

  @override
  String compile(_ParamCompiler compiler) {
    if (predicates.isEmpty) {
      return '';
    }
    final joiner = useOr ? ' OR ' : ' AND ';
    final inner = predicates
        .map((p) => p.compile(compiler))
        .where((s) => s.isNotEmpty)
        .join(joiner);
    return inner.isEmpty ? '' : '($inner)';
  }
}

final class _RawPredicate extends _Predicate {
  const _RawPredicate(this.sql, this.params);

  final String sql;
  final List<Object?> params;

  @override
  String compile(_ParamCompiler compiler) {
    var out = sql;
    for (final value in params) {
      final ph = compiler.bind(value);
      final idx = out.indexOf('?');
      if (idx == -1) {
        throw ArgumentError(
          'Raw predicate has more parameters than "?" placeholders: $sql',
        );
      }
      out = out.replaceFirst('?', ph);
    }
    return out;
  }
}

/// A predicate builder used inside [QueryBuilder.whereGroup] and
/// [QueryBuilder.orWhereGroup].
class WhereBuilder {
  final List<_Predicate> _predicates = [];

  /// Adds a comparison predicate (`field operator value`).
  ///
  /// When [value] is `null`, `=` compiles to `IS NULL` and `!=`/`<>` compiles
  /// to `IS NOT NULL`.
  void where(
    String field,
    String operator,
    Object? value, {
    bool when = true,
  }) {
    if (!when) return;
    _predicates.add(
      _ComparisonPredicate(
        validateIdentifier(field, label: 'field'),
        validateOperator(operator),
        value,
      ),
    );
  }

  /// Shorthand for `where(field, '=', value)`.
  void whereEq(String field, Object? value, {bool when = true}) =>
      where(field, '=', value, when: when);

  /// Shorthand for `where(field, '!=', value)`.
  void whereNotEq(String field, Object? value, {bool when = true}) =>
      where(field, '!=', value, when: when);

  /// Adds `field IS NULL`.
  void whereNull(String field, {bool when = true}) {
    if (!when) return;
    _predicates.add(
      _NullPredicate(validateIdentifier(field, label: 'field'), negated: false),
    );
  }

  /// Adds `field IS NOT NULL`.
  void whereNotNull(String field, {bool when = true}) {
    if (!when) return;
    _predicates.add(
      _NullPredicate(validateIdentifier(field, label: 'field'), negated: true),
    );
  }

  /// Adds `field = value` only when [value] is non-null and non-empty after trim.
  void whereIfNotEmpty(String field, Object? value) {
    final isNotEmpty = value != null && value.toString().trim().isNotEmpty;
    whereEq(field, value, when: isNotEmpty);
  }

  /// Adds `field IN (...)`. When [values] is empty, emits `1 = 0` so zero rows
  /// match instead of silently removing the filter.
  void whereIn(String field, List<Object?> values, {bool when = true}) {
    if (!when) return;
    _predicates.add(
      _InPredicate(
        validateIdentifier(field, label: 'field'),
        List.unmodifiable(values),
        negated: false,
      ),
    );
  }

  /// Adds `field NOT IN (...)`. When [values] is empty, emits `1 = 1`.
  void whereNotIn(String field, List<Object?> values, {bool when = true}) {
    if (!when) return;
    _predicates.add(
      _InPredicate(
        validateIdentifier(field, label: 'field'),
        List.unmodifiable(values),
        negated: true,
      ),
    );
  }

  /// Adds `field LIKE pattern`.
  void whereLike(String field, String pattern, {bool when = true}) =>
      where(field, 'LIKE', pattern, when: when);

  /// Adds `field BETWEEN min AND max`.
  void whereBetween(
    String field,
    Object? min,
    Object? max, {
    bool when = true,
  }) {
    if (!when) return;
    _predicates.add(
      _BetweenPredicate(validateIdentifier(field, label: 'field'), min, max),
    );
  }

  /// Adds a nested parenthesized `AND` group.
  void group(void Function(WhereBuilder q) build, {bool when = true}) {
    if (!when) return;
    final nested = WhereBuilder();
    build(nested);
    if (nested._predicates.isNotEmpty) {
      _predicates.add(_GroupPredicate(nested._predicates, useOr: false));
    }
  }

  /// Adds a nested parenthesized `OR` group.
  void orGroup(void Function(WhereBuilder q) build, {bool when = true}) {
    if (!when) return;
    final nested = WhereBuilder();
    build(nested);
    if (nested._predicates.isNotEmpty) {
      _predicates.add(_GroupPredicate(nested._predicates, useOr: true));
    }
  }

  /// Adds a raw SQL predicate. Never interpolate untrusted user input into
  /// [sql]; pass values via [params] matching `?` placeholders in [sql].
  void whereRaw(
    String sql, {
    List<Object?> params = const [],
    bool when = true,
  }) {
    if (!when) return;
    final trimmed = sql.trim();
    if (trimmed.isEmpty) return;
    _predicates.add(_RawPredicate(trimmed, List.unmodifiable(params)));
  }
}

sealed class _JoinClause {
  const _JoinClause(this.type);
  final JoinType type;

  String get keyword => switch (type) {
        JoinType.inner => 'INNER JOIN',
        JoinType.left => 'LEFT JOIN',
        JoinType.right => 'RIGHT JOIN',
        JoinType.full => 'FULL JOIN',
      };

  String compile(_ParamCompiler compiler);
}

final class _TableJoin extends _JoinClause {
  const _TableJoin(
    super.type,
    this.table,
    this.alias,
    this.leftColumn,
    this.operator,
    this.rightColumn,
  );

  final String table;
  final String? alias;
  final String leftColumn;
  final String operator;
  final String rightColumn;

  @override
  String compile(_ParamCompiler compiler) {
    final d = compiler.dialect;
    final target = alias == null
        ? d.quoteIdentifier(table)
        : '${d.quoteIdentifier(table)} AS ${d.quotePart(alias!)}';
    return '$keyword $target ON '
        '${d.quoteIdentifier(leftColumn)} $operator ${d.quoteIdentifier(rightColumn)}';
  }
}

final class _SubqueryJoin extends _JoinClause {
  const _SubqueryJoin(
    super.type,
    this.subquery,
    this.alias,
    this.leftColumn,
    this.operator,
    this.rightColumn,
  );

  final QueryBuilder subquery;
  final String alias;
  final String leftColumn;
  final String operator;
  final String rightColumn;

  @override
  String compile(_ParamCompiler compiler) {
    final d = compiler.dialect;
    final subSql = subquery._compileWith(compiler);
    return '$keyword ($subSql) AS ${d.quotePart(alias)} ON '
        '${d.quoteIdentifier(leftColumn)} $operator ${d.quoteIdentifier(rightColumn)}';
  }
}

final class _RawJoin extends _JoinClause {
  const _RawJoin(super.type, this.table, this.onSql);

  final String table;
  final String onSql;

  @override
  String compile(_ParamCompiler compiler) {
    final d = compiler.dialect;
    return '$keyword ${d.quoteIdentifier(table)} ON $onSql';
  }
}

class _OrderBy {
  const _OrderBy(this.column, this.ascending);
  final String column;
  final bool ascending;
}

class _SelectItem {
  const _SelectItem(this.expression, {this.isRaw = false, this.alias});
  final String expression;
  final bool isRaw;
  final String? alias;
}

/// Immutable, zero-dependency, multi-dialect parameterized SQL query builder.
///
/// Every fluent method returns a new [QueryBuilder] instance, making it safe
/// to share a base query across concurrent requests or branch it for both
/// `data` and `count()` queries.
class QueryBuilder {
  QueryBuilder._({
    required this.dialect,
    required _QueryKind kind,
    String? table,
    String? tableAlias,
    QueryBuilder? fromSubquery,
    List<_SelectItem> columns = const [],
    List<_JoinClause> joins = const [],
    List<_Predicate> wheres = const [],
    List<String> groupBys = const [],
    List<_OrderBy> orderBys = const [],
    Map<String, Object?> values = const {},
    Map<String, String> rawExpressions = const {},
    List<Map<String, Object?>> batchValues = const [],
    int? limit,
    int? offset,
  })  : _kind = kind,
        _table = table,
        _tableAlias = tableAlias,
        _fromSubquery = fromSubquery,
        _columns = List.unmodifiable(columns),
        _joins = List.unmodifiable(joins),
        _wheres = List.unmodifiable(wheres),
        _groupBys = List.unmodifiable(groupBys),
        _orderBys = List.unmodifiable(orderBys),
        _values = Map.unmodifiable(values),
        _rawExpressions = Map.unmodifiable(rawExpressions),
        _batchValues = List.unmodifiable(
          batchValues.map(Map<String, Object?>.unmodifiable),
        ),
        _limit = limit,
        _offset = offset;

  /// Creates a `SELECT` query targeting [table].
  factory QueryBuilder.select(
    String table, {
    String? alias,
    SqlDialect dialect = SqlDialect.postgres,
  }) {
    return QueryBuilder._(
      dialect: dialect,
      kind: _QueryKind.select,
      table: validateIdentifier(table, label: 'table'),
      tableAlias: alias == null ? null : validateAlias(alias),
    );
  }

  /// Creates a `SELECT` query reading from a [subquery] (`FROM (...) AS alias`).
  factory QueryBuilder.fromSubquery(
    QueryBuilder subquery, {
    required String alias,
    SqlDialect? dialect,
  }) {
    if (subquery._kind != _QueryKind.select) {
      throw ArgumentError('FROM subquery must be a SELECT query.');
    }
    return QueryBuilder._(
      dialect: dialect ?? subquery.dialect,
      kind: _QueryKind.select,
      fromSubquery: subquery,
      tableAlias: validateAlias(alias),
    );
  }

  /// Creates an `INSERT INTO` query targeting [table].
  factory QueryBuilder.insert(
    String table,
    Map<String, Object?> values, {
    SqlDialect dialect = SqlDialect.postgres,
  }) {
    if (values.isEmpty) {
      throw ArgumentError.value(values, 'values', 'Cannot be empty.');
    }
    final validated = <String, Object?>{
      for (final entry in values.entries)
        validateIdentifier(entry.key, label: 'column'): entry.value,
    };
    return QueryBuilder._(
      dialect: dialect,
      kind: _QueryKind.insert,
      table: validateIdentifier(table, label: 'table'),
      values: validated,
    );
  }

  /// Creates a batched `INSERT INTO ... VALUES (...), (...)` query targeting
  /// [table]. All rows must have the exact same column set.
  factory QueryBuilder.insertMany(
    String table,
    List<Map<String, Object?>> rows, {
    SqlDialect dialect = SqlDialect.postgres,
  }) {
    if (rows.isEmpty) {
      throw ArgumentError.value(rows, 'rows', 'Cannot be empty.');
    }
    final firstKeys = rows.first.keys
        .map((k) => validateIdentifier(k, label: 'column'))
        .toList(growable: false);
    if (firstKeys.isEmpty) {
      throw ArgumentError('Rows in insertMany cannot be empty maps.');
    }
    final expectedSet = firstKeys.toSet();
    final validatedRows = <Map<String, Object?>>[];
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      final normalized = <String, Object?>{
        for (final entry in row.entries)
          validateIdentifier(entry.key, label: 'column'): entry.value,
      };
      if (normalized.length != expectedSet.length ||
          !normalized.keys.every(expectedSet.contains)) {
        throw ArgumentError(
          'Row $i keys ${normalized.keys.toList()} do not match expected columns $firstKeys.',
        );
      }
      validatedRows.add(normalized);
    }
    return QueryBuilder._(
      dialect: dialect,
      kind: _QueryKind.insertMany,
      table: validateIdentifier(table, label: 'table'),
      batchValues: validatedRows,
    );
  }

  /// Creates an `UPDATE` query targeting [table].
  factory QueryBuilder.update(
    String table,
    Map<String, Object?> values, {
    Map<String, String> rawExpressions = const {},
    SqlDialect dialect = SqlDialect.postgres,
  }) {
    if (values.isEmpty && rawExpressions.isEmpty) {
      throw ArgumentError(
        'UPDATE requires at least one value or rawExpression.',
      );
    }
    final validatedValues = <String, Object?>{
      for (final entry in values.entries)
        validateIdentifier(entry.key, label: 'column'): entry.value,
    };
    final validatedExprs = <String, String>{
      for (final entry in rawExpressions.entries)
        validateIdentifier(entry.key, label: 'column'): entry.value,
    };
    return QueryBuilder._(
      dialect: dialect,
      kind: _QueryKind.update,
      table: validateIdentifier(table, label: 'table'),
      values: validatedValues,
      rawExpressions: validatedExprs,
    );
  }

  /// Creates a `DELETE FROM` query targeting [table].
  factory QueryBuilder.delete(
    String table, {
    SqlDialect dialect = SqlDialect.postgres,
  }) {
    return QueryBuilder._(
      dialect: dialect,
      kind: _QueryKind.delete,
      table: validateIdentifier(table, label: 'table'),
    );
  }

  /// Target SQL dialect for this query.
  final SqlDialect dialect;

  final _QueryKind _kind;
  final String? _table;
  final String? _tableAlias;
  final QueryBuilder? _fromSubquery;
  final List<_SelectItem> _columns;
  final List<_JoinClause> _joins;
  final List<_Predicate> _wheres;
  final List<String> _groupBys;
  final List<_OrderBy> _orderBys;
  final Map<String, Object?> _values;
  final Map<String, String> _rawExpressions;
  final List<Map<String, Object?>> _batchValues;
  final int? _limit;
  final int? _offset;

  QueryBuilder _copyWith({
    List<_SelectItem>? columns,
    List<_JoinClause>? joins,
    List<_Predicate>? wheres,
    List<String>? groupBys,
    List<_OrderBy>? orderBys,
    int? limit,
    int? offset,
    bool clearLimit = false,
    bool clearOffset = false,
    bool clearOrderBy = false,
    bool clearColumns = false,
  }) {
    return QueryBuilder._(
      dialect: dialect,
      kind: _kind,
      table: _table,
      tableAlias: _tableAlias,
      fromSubquery: _fromSubquery,
      columns: clearColumns ? const [] : (columns ?? _columns),
      joins: joins ?? _joins,
      wheres: wheres ?? _wheres,
      groupBys: groupBys ?? _groupBys,
      orderBys: clearOrderBy ? const [] : (orderBys ?? _orderBys),
      values: _values,
      rawExpressions: _rawExpressions,
      batchValues: _batchValues,
      limit: clearLimit ? null : (limit ?? _limit),
      offset: clearOffset ? null : (offset ?? _offset),
    );
  }

  /// Appends validated columns (or `*` / `table.*`) to the `SELECT` list.
  QueryBuilder columns(List<String> cols) {
    final items = cols.map((c) => _SelectItem(c.trim())).toList();
    return _copyWith(columns: [..._columns, ...items]);
  }

  /// Appends a single column with an explicit `AS alias`.
  QueryBuilder selectAs(String column, String alias) {
    return _copyWith(
      columns: [
        ..._columns,
        _SelectItem(
          validateIdentifier(column, label: 'column'),
          alias: validateAlias(alias),
        ),
      ],
    );
  }

  /// Appends a raw SQL select expression. Never interpolate untrusted input.
  QueryBuilder selectRaw(String expression, {String? alias}) {
    return _copyWith(
      columns: [
        ..._columns,
        _SelectItem(
          expression.trim(),
          isRaw: true,
          alias: alias == null ? null : validateAlias(alias),
        ),
      ],
    );
  }

  /// Adds a comparison predicate (`field operator value`).
  QueryBuilder where(
    String field,
    String operator,
    Object? value, {
    bool when = true,
  }) {
    if (!when) return this;
    return _copyWith(
      wheres: [
        ..._wheres,
        _ComparisonPredicate(
          validateIdentifier(field, label: 'field'),
          validateOperator(operator),
          value,
        ),
      ],
    );
  }

  /// Shorthand for `where(field, '=', value)`. When [value] is `null`, emits
  /// `IS NULL`.
  QueryBuilder whereEq(String field, Object? value, {bool when = true}) =>
      where(field, '=', value, when: when);

  /// Shorthand for `where(field, '!=', value)`. When [value] is `null`, emits
  /// `IS NOT NULL`.
  QueryBuilder whereNotEq(String field, Object? value, {bool when = true}) =>
      where(field, '!=', value, when: when);

  /// Adds `field IS NULL`.
  QueryBuilder whereNull(String field, {bool when = true}) {
    if (!when) return this;
    return _copyWith(
      wheres: [
        ..._wheres,
        _NullPredicate(
          validateIdentifier(field, label: 'field'),
          negated: false,
        ),
      ],
    );
  }

  /// Adds `field IS NOT NULL`.
  QueryBuilder whereNotNull(String field, {bool when = true}) {
    if (!when) return this;
    return _copyWith(
      wheres: [
        ..._wheres,
        _NullPredicate(
          validateIdentifier(field, label: 'field'),
          negated: true,
        ),
      ],
    );
  }

  /// Adds `field = value` only when [value] is non-null and non-empty.
  QueryBuilder whereIfNotEmpty(String field, Object? value) {
    final isNotEmpty = value != null && value.toString().trim().isNotEmpty;
    return whereEq(field, value, when: isNotEmpty);
  }

  /// Adds `field IN (...)`. When [values] is empty, emits `1 = 0`.
  QueryBuilder whereIn(
    String field,
    List<Object?> values, {
    bool when = true,
  }) {
    if (!when) return this;
    return _copyWith(
      wheres: [
        ..._wheres,
        _InPredicate(
          validateIdentifier(field, label: 'field'),
          List.unmodifiable(values),
          negated: false,
        ),
      ],
    );
  }

  /// Adds `field NOT IN (...)`. When [values] is empty, emits `1 = 1`.
  QueryBuilder whereNotIn(
    String field,
    List<Object?> values, {
    bool when = true,
  }) {
    if (!when) return this;
    return _copyWith(
      wheres: [
        ..._wheres,
        _InPredicate(
          validateIdentifier(field, label: 'field'),
          List.unmodifiable(values),
          negated: true,
        ),
      ],
    );
  }

  /// Adds `field LIKE pattern`.
  QueryBuilder whereLike(String field, String pattern, {bool when = true}) =>
      where(field, 'LIKE', pattern, when: when);

  /// Adds `field BETWEEN min AND max`.
  QueryBuilder whereBetween(
    String field,
    Object? min,
    Object? max, {
    bool when = true,
  }) {
    if (!when) return this;
    return _copyWith(
      wheres: [
        ..._wheres,
        _BetweenPredicate(validateIdentifier(field, label: 'field'), min, max),
      ],
    );
  }

  /// Adds a nested parenthesized `AND` predicate group.
  QueryBuilder whereGroup(
    void Function(WhereBuilder q) build, {
    bool when = true,
  }) {
    if (!when) return this;
    final builder = WhereBuilder();
    build(builder);
    if (builder._predicates.isEmpty) return this;
    return _copyWith(
      wheres: [
        ..._wheres,
        _GroupPredicate(builder._predicates, useOr: false),
      ],
    );
  }

  /// Adds a nested parenthesized `OR` predicate group.
  QueryBuilder orWhereGroup(
    void Function(WhereBuilder q) build, {
    bool when = true,
  }) {
    if (!when) return this;
    final builder = WhereBuilder();
    build(builder);
    if (builder._predicates.isEmpty) return this;
    return _copyWith(
      wheres: [
        ..._wheres,
        _GroupPredicate(builder._predicates, useOr: true),
      ],
    );
  }

  /// Adds a raw SQL `WHERE` predicate. Never interpolate untrusted user input
  /// into [sql]; pass values via [params] matching `?` placeholders in [sql].
  QueryBuilder whereRaw(
    String sql, {
    List<Object?> params = const [],
    bool when = true,
  }) {
    if (!when) return this;
    final trimmed = sql.trim();
    if (trimmed.isEmpty) return this;
    return _copyWith(
      wheres: [
        ..._wheres,
        _RawPredicate(trimmed, List.unmodifiable(params)),
      ],
    );
  }

  /// Adds a validated `JOIN table [AS alias] ON left operator right`.
  QueryBuilder join(
    String table,
    String leftColumn,
    String rightColumn, {
    String? alias,
    String operator = '=',
    JoinType type = JoinType.left,
    bool when = true,
  }) {
    if (!when) return this;
    return _copyWith(
      joins: [
        ..._joins,
        _TableJoin(
          type,
          validateIdentifier(table, label: 'table'),
          alias == null ? null : validateAlias(alias),
          validateIdentifier(leftColumn, label: 'leftColumn'),
          validateOperator(operator),
          validateIdentifier(rightColumn, label: 'rightColumn'),
        ),
      ],
    );
  }

  /// Adds a `JOIN (subquery) AS alias ON left operator right`, safely merging
  /// subquery parameters with the same local parameter counter.
  QueryBuilder joinSubquery(
    QueryBuilder subquery, {
    required String alias,
    required String leftColumn,
    required String rightColumn,
    String operator = '=',
    JoinType type = JoinType.left,
    bool when = true,
  }) {
    if (!when) return this;
    if (subquery._kind != _QueryKind.select) {
      throw ArgumentError('JOIN subquery must be a SELECT query.');
    }
    return _copyWith(
      joins: [
        ..._joins,
        _SubqueryJoin(
          type,
          subquery,
          validateAlias(alias),
          validateIdentifier(leftColumn, label: 'leftColumn'),
          validateOperator(operator),
          validateIdentifier(rightColumn, label: 'rightColumn'),
        ),
      ],
    );
  }

  /// Adds a raw `JOIN ... ON onSql`. Never interpolate untrusted user input.
  QueryBuilder joinRaw(
    String table,
    String onSql, {
    JoinType type = JoinType.left,
    bool when = true,
  }) {
    if (!when) return this;
    return _copyWith(
      joins: [
        ..._joins,
        _RawJoin(type, validateIdentifier(table, label: 'table'), onSql.trim()),
      ],
    );
  }

  /// Appends validated `GROUP BY` columns.
  QueryBuilder groupBy(List<String> columns) {
    final validated =
        columns.map((c) => validateIdentifier(c, label: 'groupBy')).toList();
    return _copyWith(groupBys: [..._groupBys, ...validated]);
  }

  /// Appends a validated `ORDER BY` clause.
  QueryBuilder orderBy(
    String column, {
    bool ascending = true,
    bool when = true,
  }) {
    if (!when) return this;
    return _copyWith(
      orderBys: [
        ..._orderBys,
        _OrderBy(validateIdentifier(column, label: 'orderBy'), ascending),
      ],
    );
  }

  /// Sets `LIMIT count [OFFSET offset]`.
  QueryBuilder limit(int count, {int? offset}) {
    if (count < 0) {
      throw ArgumentError.value(count, 'count', 'Must be >= 0.');
    }
    if (offset != null && offset < 0) {
      throw ArgumentError.value(offset, 'offset', 'Must be >= 0.');
    }
    return _copyWith(
      limit: count,
      offset: offset,
      clearOffset: offset == null,
    );
  }

  /// Sets `LIMIT` and `OFFSET` from 1-based [page] and [perPage].
  QueryBuilder paginate(int page, int perPage) {
    if (page < 1) {
      throw ArgumentError.value(page, 'page', 'Must be >= 1.');
    }
    if (perPage < 1) {
      throw ArgumentError.value(perPage, 'perPage', 'Must be >= 1.');
    }
    return limit(perPage, offset: (page - 1) * perPage);
  }

  /// Builds an immutable `COUNT(*)` query matching the same `FROM`, `JOIN`, and
  /// `WHERE` clauses. Automatically wraps in a subquery when `GROUP BY` is
  /// present so the row count is accurate.
  BuiltSql buildCount() {
    if (_kind != _QueryKind.select) {
      throw StateError('buildCount() is only supported for SELECT queries.');
    }
    final base =
        _copyWith(clearLimit: true, clearOffset: true, clearOrderBy: true);
    if (_groupBys.isNotEmpty) {
      return QueryBuilder.fromSubquery(
        base,
        alias: '_count_sub',
        dialect: dialect,
      ).selectRaw('COUNT(*)', alias: 'total').build();
    }
    return base
        ._copyWith(clearColumns: true)
        .selectRaw('COUNT(*)', alias: 'total')
        .build();
  }

  /// Compiles this query into an immutable [BuiltSql].
  BuiltSql build() {
    final compiler = _ParamCompiler(dialect);
    final sql = _compileWith(compiler);
    return BuiltSql(
      dialect: dialect,
      sql: sql,
      params: compiler.named,
      positionalParams: compiler.positional,
    );
  }

  String _compileWith(_ParamCompiler compiler) {
    return switch (_kind) {
      _QueryKind.select => _compileSelect(compiler),
      _QueryKind.insert => _compileInsert(compiler),
      _QueryKind.insertMany => _compileInsertMany(compiler),
      _QueryKind.update => _compileUpdate(compiler),
      _QueryKind.delete => _compileDelete(compiler),
    };
  }

  String _compileSelect(_ParamCompiler compiler) {
    final d = compiler.dialect;
    final cols = _columns.isEmpty
        ? '*'
        : _columns.map((c) {
            final expr =
                c.isRaw ? c.expression : quoteIdentifierOrStar(c.expression, d);
            return c.alias == null ? expr : '$expr AS ${d.quotePart(c.alias!)}';
          }).join(', ');

    final from = _fromSubquery != null
        ? '(${_fromSubquery._compileWith(compiler)}) AS ${d.quotePart(_tableAlias!)}'
        : _tableAlias == null
            ? d.quoteIdentifier(_table!)
            : '${d.quoteIdentifier(_table!)} AS ${d.quotePart(_tableAlias)}';

    final buf = StringBuffer('SELECT $cols FROM $from');

    for (final join in _joins) {
      buf
        ..write(' ')
        ..write(join.compile(compiler));
    }

    _writeWhere(buf, compiler);

    if (_groupBys.isNotEmpty) {
      buf
        ..write(' GROUP BY ')
        ..write(_groupBys.map(d.quoteIdentifier).join(', '));
    }

    if (_orderBys.isNotEmpty) {
      final orders = _orderBys
          .map((o) =>
              '${d.quoteIdentifier(o.column)} ${o.ascending ? 'ASC' : 'DESC'}')
          .join(', ');
      buf
        ..write(' ORDER BY ')
        ..write(orders);
    }

    if (_limit != null) {
      buf
        ..write(' LIMIT ')
        ..write(_limit);
      if (_offset != null && _offset > 0) {
        buf
          ..write(' OFFSET ')
          ..write(_offset);
      }
    }

    return buf.toString();
  }

  String _compileInsert(_ParamCompiler compiler) {
    final d = compiler.dialect;
    final cols = _values.keys.map(d.quoteIdentifier).join(', ');
    final placeholders = _values.values.map(compiler.bind).join(', ');
    return 'INSERT INTO ${d.quoteIdentifier(_table!)} ($cols) VALUES ($placeholders)';
  }

  String _compileInsertMany(_ParamCompiler compiler) {
    final d = compiler.dialect;
    final columnOrder = _batchValues.first.keys.toList(growable: false);
    final cols = columnOrder.map(d.quoteIdentifier).join(', ');
    final rowSqls = _batchValues.map((row) {
      final phs = columnOrder.map((k) => compiler.bind(row[k])).join(', ');
      return '($phs)';
    }).join(', ');
    return 'INSERT INTO ${d.quoteIdentifier(_table!)} ($cols) VALUES $rowSqls';
  }

  String _compileUpdate(_ParamCompiler compiler) {
    final d = compiler.dialect;
    final sets = <String>[
      for (final entry in _values.entries)
        '${d.quoteIdentifier(entry.key)} = ${compiler.bind(entry.value)}',
      for (final entry in _rawExpressions.entries)
        '${d.quoteIdentifier(entry.key)} = ${entry.value}',
    ];
    final buf = StringBuffer(
      'UPDATE ${d.quoteIdentifier(_table!)} SET ${sets.join(', ')}',
    );
    _writeWhere(buf, compiler);
    return buf.toString();
  }

  String _compileDelete(_ParamCompiler compiler) {
    final d = compiler.dialect;
    final buf = StringBuffer('DELETE FROM ${d.quoteIdentifier(_table!)}');
    _writeWhere(buf, compiler);
    return buf.toString();
  }

  void _writeWhere(StringBuffer buf, _ParamCompiler compiler) {
    if (_wheres.isEmpty) return;
    final parts = _wheres
        .map((p) => p.compile(compiler))
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    if (parts.isEmpty) return;
    buf
      ..write(' WHERE ')
      ..write(parts.join(' AND '));
  }
}
