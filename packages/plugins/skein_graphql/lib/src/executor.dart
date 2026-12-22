import 'package:skein/skein.dart';

/// Parsed GraphQL request payload passed to [GraphQLExecutor].
class GraphQLRequest {
  /// Creates a [GraphQLRequest].
  GraphQLRequest({
    required this.query,
    this.operationName,
    Map<String, Object?> variables = const {},
  }) : variables = Map.unmodifiable(variables);

  /// Validated GraphQL document string.
  final String query;

  /// Optional operation name to execute.
  final String? operationName;

  /// Optional variable map.
  final Map<String, Object?> variables;
}

/// Per-request execution context provided to [GraphQLExecutor].
class GraphQLContext {
  /// Creates a [GraphQLContext].
  const GraphQLContext({
    required this.request,
    required this.container,
    required this.cancellationToken,
  });

  /// Underlying HTTP request.
  final SkeinRequest request;

  /// Request-scoped DI container.
  final Container container;

  /// Request cancellation token.
  final CancellationToken cancellationToken;
}

/// GraphQL execution result serialized to `{ "data": ..., "errors": ... }`.
class GraphQLResult {
  /// Creates a [GraphQLResult].
  const GraphQLResult({
    this.data,
    this.errors = const [],
  });

  /// Execution data payload, or `null` on failure.
  final Object? data;

  /// Formatted GraphQL error entries.
  final List<Map<String, Object?>> errors;

  /// Serializes this result into a JSON-encodable response body.
  Map<String, Object?> toJson() => <String, Object?>{
        if (data != null || errors.isEmpty) 'data': data,
        if (errors.isNotEmpty) 'errors': errors,
      };
}

/// Port interface implemented by a concrete GraphQL engine adapter or custom
/// schema runner.
abstract interface class GraphQLExecutor {
  /// Executes [request] under [context].
  Future<GraphQLResult> execute(
    GraphQLRequest request,
    GraphQLContext context,
  );
}
