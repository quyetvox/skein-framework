/// Static safety metrics extracted from a GraphQL query document.
class GraphQLQueryAnalysis {
  /// Creates a [GraphQLQueryAnalysis].
  const GraphQLQueryAnalysis({
    required this.depth,
    required this.fieldCount,
    required this.hasIntrospection,
  });

  /// Maximum brace nesting depth (`{ ... }`).
  final int depth;

  /// Approximate number of field identifiers selected inside braces.
  final int fieldCount;

  /// Whether `__schema` or `__type` appears as an identifier outside strings
  /// and comments.
  final bool hasIntrospection;
}

/// Thrown when a GraphQL document has unbalanced braces or unclosed strings.
class GraphQLSyntaxException implements Exception {
  /// Creates a [GraphQLSyntaxException].
  const GraphQLSyntaxException(this.message);

  /// Error description.
  final String message;

  @override
  String toString() => 'GraphQLSyntaxException: $message';
}

/// Performs a single-pass lexical scan of [query] to compute nesting depth,
/// approximate field count (complexity), and introspection usage while ignoring
/// comments and string literals.
GraphQLQueryAnalysis analyzeGraphQLQuery(String query) {
  var i = 0;
  final n = query.length;
  var currentDepth = 0;
  var maxDepth = 0;
  var parenDepth = 0;
  var fieldCount = 0;
  var hasIntrospection = false;

  while (i < n) {
    final code = query.codeUnitAt(i);

    // Line comment: # ... \n
    if (code == 0x23) {
      while (i < n && query.codeUnitAt(i) != 0x0A) {
        i++;
      }
      continue;
    }

    // String or block string: "..." or """..."""
    if (code == 0x22) {
      final isBlock = i + 2 < n &&
          query.codeUnitAt(i + 1) == 0x22 &&
          query.codeUnitAt(i + 2) == 0x22;
      if (isBlock) {
        i += 3;
        var closed = false;
        while (i < n) {
          if (query.codeUnitAt(i) == 0x5C && i + 1 < n) {
            i += 2;
            continue;
          }
          if (i + 2 < n &&
              query.codeUnitAt(i) == 0x22 &&
              query.codeUnitAt(i + 1) == 0x22 &&
              query.codeUnitAt(i + 2) == 0x22) {
            i += 3;
            closed = true;
            break;
          }
          i++;
        }
        if (!closed) {
          throw const GraphQLSyntaxException('Unclosed block string literal.');
        }
      } else {
        i++;
        var closed = false;
        while (i < n) {
          final c = query.codeUnitAt(i);
          if (c == 0x5C && i + 1 < n) {
            i += 2;
            continue;
          }
          if (c == 0x22) {
            i++;
            closed = true;
            break;
          }
          if (c == 0x0A || c == 0x0D) {
            break;
          }
          i++;
        }
        if (!closed) {
          throw const GraphQLSyntaxException('Unclosed string literal.');
        }
      }
      continue;
    }

    // Selection set braces.
    if (code == 0x7B) {
      currentDepth++;
      if (currentDepth > maxDepth) {
        maxDepth = currentDepth;
      }
      i++;
      continue;
    }
    if (code == 0x7D) {
      currentDepth--;
      if (currentDepth < 0) {
        throw const GraphQLSyntaxException('Unexpected closing brace "}".');
      }
      i++;
      continue;
    }

    // Argument list parentheses (arguments do not count as selected fields).
    if (code == 0x28) {
      parenDepth++;
      i++;
      continue;
    }
    if (code == 0x29) {
      parenDepth--;
      if (parenDepth < 0) {
        throw const GraphQLSyntaxException('Unexpected closing paren ")".');
      }
      i++;
      continue;
    }

    // Identifiers: [_A-Za-z][_0-9A-Za-z]*
    if (_isNameStart(code)) {
      final start = i;
      i++;
      while (i < n && _isNameContinue(query.codeUnitAt(i))) {
        i++;
      }
      final name = query.substring(start, i);
      if (name == '__schema' || name == '__type') {
        hasIntrospection = true;
      }
      if (currentDepth > 0 && parenDepth == 0) {
        fieldCount++;
      }
      continue;
    }

    i++;
  }

  if (currentDepth != 0) {
    throw const GraphQLSyntaxException('Unclosed selection set brace "{".');
  }
  if (parenDepth != 0) {
    throw const GraphQLSyntaxException('Unclosed argument list paren "(".');
  }

  return GraphQLQueryAnalysis(
    depth: maxDepth,
    fieldCount: fieldCount,
    hasIntrospection: hasIntrospection,
  );
}

bool _isNameStart(int c) =>
    c == 0x5F || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);

bool _isNameContinue(int c) => _isNameStart(c) || (c >= 0x30 && c <= 0x39);
