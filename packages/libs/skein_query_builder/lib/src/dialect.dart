/// Supported SQL dialects for identifier quoting, parameter placeholders, and
/// pagination syntax.
enum SqlDialect {
  /// PostgreSQL: `"ident"` quotes, `@p0` named placeholders, `LIMIT n OFFSET m`.
  postgres,

  /// MySQL / MariaDB: `` `ident` `` quotes, `?` positional placeholders,
  /// `LIMIT n OFFSET m`.
  mysql,

  /// SQLite: `"ident"` quotes, `?` positional placeholders, `LIMIT n OFFSET m`.
  sqlite;

  /// Character used to quote SQL identifiers in this dialect.
  String get quoteChar => this == SqlDialect.mysql ? '`' : '"';

  /// Quotes a validated identifier part (e.g. `users` or `email`).
  String quotePart(String part) {
    final q = quoteChar;
    return '$q$part$q';
  }

  /// Quotes a validated identifier, supporting dotted paths (`users.email`).
  String quoteIdentifier(String identifier) {
    return identifier.split('.').map(quotePart).join('.');
  }

  /// Formats a placeholder for the given parameter [name] (`p0`, `p1`, ...).
  String placeholder(String name) {
    return switch (this) {
      SqlDialect.postgres => '@$name',
      SqlDialect.mysql => '?',
      SqlDialect.sqlite => '?',
    };
  }
}
