import 'dialect.dart';

final RegExp _identifierPattern =
    RegExp(r'^[a-zA-Z_][a-zA-Z0-9_]*(\.[a-zA-Z_][a-zA-Z0-9_]*)*$');

final RegExp _aliasPattern = RegExp(r'^[a-zA-Z_][a-zA-Z0-9_]*$');

/// Allowed comparison operators for parameterized predicates.
const Set<String> allowedOperators = {
  '=',
  '!=',
  '<>',
  '<',
  '<=',
  '>',
  '>=',
  'LIKE',
  'ILIKE',
  'NOT LIKE',
};

/// Validates that [identifier] matches a safe SQL identifier or dotted path
/// (`column` or `table.column`).
String validateIdentifier(String identifier, {String label = 'identifier'}) {
  final trimmed = identifier.trim();
  if (!_identifierPattern.hasMatch(trimmed)) {
    throw ArgumentError.value(
      identifier,
      label,
      'Invalid SQL identifier. Use only letters, digits, underscores, and dots.',
    );
  }
  return trimmed;
}

/// Validates a simple unqualified SQL alias (`[a-zA-Z_][a-zA-Z0-9_]*`).
String validateAlias(String alias, {String label = 'alias'}) {
  final trimmed = alias.trim();
  if (!_aliasPattern.hasMatch(trimmed)) {
    throw ArgumentError.value(
      alias,
      label,
      'Invalid SQL alias. Use only letters, digits, and underscores.',
    );
  }
  return trimmed;
}

/// Validates and normalizes a SQL comparison [operator].
String validateOperator(String operator) {
  final normalized =
      operator.trim().toUpperCase().replaceAll(RegExp(r'\s+'), ' ');
  if (!allowedOperators.contains(normalized)) {
    throw ArgumentError.value(
      operator,
      'operator',
      'Unsupported SQL operator. Allowed: ${allowedOperators.join(', ')}.',
    );
  }
  return normalized;
}

/// Quotes a validated identifier for [dialect], preserving `col AS alias`
/// syntax when present.
String quoteIdentifierOrStar(String column, SqlDialect dialect) {
  final trimmed = column.trim();
  if (trimmed == '*') {
    return '*';
  }
  if (trimmed.endsWith('.*')) {
    final prefix = validateIdentifier(
      trimmed.substring(0, trimmed.length - 2),
      label: 'column',
    );
    return '${dialect.quoteIdentifier(prefix)}.*';
  }
  return dialect.quoteIdentifier(validateIdentifier(trimmed, label: 'column'));
}
