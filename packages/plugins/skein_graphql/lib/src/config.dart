/// Configuration for [SkeinGraphQLModule].
class GraphQLConfig {
  /// Creates a [GraphQLConfig] with secure-by-default query limits.
  GraphQLConfig({
    this.path = '/graphql',
    this.maxBodyBytes = 64 * 1024,
    this.maxQueryLength = 8192,
    this.maxDepth = 8,
    this.maxComplexity = 100,
    this.allowIntrospection = false,
    this.maskErrors = true,
  }) {
    if (!path.startsWith('/')) {
      throw ArgumentError.value(path, 'path', 'Must start with "/".');
    }
    if (maxBodyBytes < 1) {
      throw ArgumentError.value(maxBodyBytes, 'maxBodyBytes', 'Must be >= 1.');
    }
    if (maxQueryLength < 1) {
      throw ArgumentError.value(
        maxQueryLength,
        'maxQueryLength',
        'Must be >= 1.',
      );
    }
    if (maxDepth < 1) {
      throw ArgumentError.value(maxDepth, 'maxDepth', 'Must be >= 1.');
    }
    if (maxComplexity < 1) {
      throw ArgumentError.value(
        maxComplexity,
        'maxComplexity',
        'Must be >= 1.',
      );
    }
  }

  /// HTTP route path mounted for GraphQL `POST` requests.
  final String path;

  /// Maximum HTTP request body size in bytes.
  final int maxBodyBytes;

  /// Maximum allowed GraphQL query string length (in UTF-16 code units).
  final int maxQueryLength;

  /// Maximum allowed selection-set brace nesting depth.
  final int maxDepth;

  /// Maximum estimated field/identifier count inside selection sets.
  final int maxComplexity;

  /// Whether `__schema` / `__type` introspection queries are allowed.
  /// Defaults to `false`.
  final bool allowIntrospection;

  /// Whether unexpected executor exceptions are masked to a generic message.
  /// Defaults to `true`.
  final bool maskErrors;
}
