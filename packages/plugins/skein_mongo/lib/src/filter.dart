import 'errors.dart';

/// Server-side code execution operators blocked by default.
const Set<String> blockedMongoOperators = {
  r'$where',
  r'$function',
  r'$accumulator',
};

/// Validates and returns an unmodifiable copy of [filter], guarding against
/// NoSQL operator injection and deeply nested query DoS.
///
/// When [allowOperators] is `false`, any key starting with `$` is rejected.
/// Even when [allowOperators] is `true`, [blockedMongoOperators] are rejected
/// unless [allowUnsafeOperators] is explicitly `true`.
Map<String, Object?> sanitizeMongoFilter(
  Map<String, Object?> filter, {
  int maxDepth = 8,
  bool allowOperators = true,
  bool allowUnsafeOperators = false,
}) {
  return _sanitizeMap(
    filter,
    depth: 1,
    maxDepth: maxDepth,
    allowOperators: allowOperators,
    allowUnsafeOperators: allowUnsafeOperators,
  );
}

/// Rejects untrusted user input maps containing `$`-prefixed keys, dotted
/// keys, or NUL bytes.
Map<String, Object?> sanitizeUserFilter(
  Map<String, Object?> input, {
  int maxDepth = 8,
}) {
  return sanitizeMongoFilter(
    input,
    maxDepth: maxDepth,
    allowOperators: false,
    allowUnsafeOperators: false,
  );
}

Map<String, Object?> _sanitizeMap(
  Map<Object?, Object?> input, {
  required int depth,
  required int maxDepth,
  required bool allowOperators,
  required bool allowUnsafeOperators,
}) {
  if (depth > maxDepth) {
    throw MongoFilterException('Filter nesting depth exceeds max ($maxDepth).');
  }

  final out = <String, Object?>{};
  for (final entry in input.entries) {
    final key = entry.key;
    if (key is! String || key.isEmpty) {
      throw const MongoFilterException(
          'Filter keys must be non-empty strings.');
    }
    if (key.contains('\u0000')) {
      throw const MongoFilterException(
          'Filter keys must not contain NUL bytes.');
    }
    if (key.startsWith(r'$')) {
      if (!allowOperators) {
        throw MongoFilterException('Operator key "$key" is not allowed.');
      }
      if (!allowUnsafeOperators && blockedMongoOperators.contains(key)) {
        throw MongoFilterException('Unsafe operator "$key" is blocked.');
      }
    } else if (!allowOperators && key.contains('.')) {
      throw MongoFilterException('Dotted key "$key" is not allowed.');
    }

    out[key] = _sanitizeValue(
      entry.value,
      depth: depth,
      maxDepth: maxDepth,
      allowOperators: allowOperators,
      allowUnsafeOperators: allowUnsafeOperators,
    );
  }
  return Map.unmodifiable(out);
}

Object? _sanitizeValue(
  Object? value, {
  required int depth,
  required int maxDepth,
  required bool allowOperators,
  required bool allowUnsafeOperators,
}) {
  if (value is Map<Object?, Object?>) {
    return _sanitizeMap(
      value,
      depth: depth + 1,
      maxDepth: maxDepth,
      allowOperators: allowOperators,
      allowUnsafeOperators: allowUnsafeOperators,
    );
  }
  if (value is List) {
    return List.unmodifiable(
      value.map(
        (item) => _sanitizeValue(
          item,
          depth: depth + 1,
          maxDepth: maxDepth,
          allowOperators: allowOperators,
          allowUnsafeOperators: allowUnsafeOperators,
        ),
      ),
    );
  }
  return value;
}
