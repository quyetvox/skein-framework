import 'dart:convert';

import 'package:skein/skein.dart';

import 'analyzer.dart';
import 'config.dart';
import 'executor.dart';

/// Skein module that mounts a secure-by-default GraphQL HTTP endpoint using a
/// pluggable [GraphQLExecutor].
class SkeinGraphQLModule extends SkeinModule {
  /// Creates a [SkeinGraphQLModule].
  SkeinGraphQLModule({
    required GraphQLExecutor executor,
    GraphQLConfig? config,
  })  : _executor = executor,
        config = config ?? GraphQLConfig();

  /// Endpoint and query safety configuration.
  final GraphQLConfig config;

  final GraphQLExecutor _executor;

  @override
  String get name => 'skein_graphql';

  @override
  void register(Container container) {
    container.registerSingleton<GraphQLExecutor>(_executor);
    container.registerSingleton<GraphQLConfig>(config);
  }

  @override
  void boot(SkeinApp app) {
    app.router.post(config.path, _handleRequest);
  }

  Future<SkeinResponse> _handleRequest(SkeinRequest req) async {
    final Object? decoded;
    try {
      final bytes = await req.readBytes(maxBytes: config.maxBodyBytes);
      decoded = jsonDecode(utf8.decode(bytes));
    } on HttpException catch (e) {
      return _errorResponse(e.statusCode, e.title);
    } on FormatException {
      return _errorResponse(400, 'Invalid JSON body.');
    } catch (_) {
      return _errorResponse(400, 'Invalid JSON body.');
    }

    if (decoded is! Map<String, Object?>) {
      return _errorResponse(400, 'Request body must be a JSON object.');
    }

    final query = decoded['query'];
    if (query is! String || query.trim().isEmpty) {
      return _errorResponse(400, 'Field "query" must be a non-empty string.');
    }
    if (query.length > config.maxQueryLength) {
      return _errorResponse(
        400,
        'Query length exceeds maximum (${config.maxQueryLength}).',
      );
    }

    final GraphQLQueryAnalysis analysis;
    try {
      analysis = analyzeGraphQLQuery(query);
    } on GraphQLSyntaxException catch (e) {
      return _errorResponse(400, e.message);
    }

    if (analysis.depth > config.maxDepth) {
      return _errorResponse(
        400,
        'Query depth (${analysis.depth}) exceeds maximum (${config.maxDepth}).',
      );
    }
    if (analysis.fieldCount > config.maxComplexity) {
      return _errorResponse(
        400,
        'Query complexity (${analysis.fieldCount}) exceeds maximum (${config.maxComplexity}).',
      );
    }
    if (analysis.hasIntrospection && !config.allowIntrospection) {
      return _errorResponse(403, 'GraphQL introspection is disabled.');
    }

    final opName = decoded['operationName'];
    if (opName != null && opName is! String) {
      return _errorResponse(400, 'Field "operationName" must be a string.');
    }

    final rawVars = decoded['variables'];
    if (rawVars != null && rawVars is! Map<String, Object?>) {
      return _errorResponse(400, 'Field "variables" must be a JSON object.');
    }

    final gqlRequest = GraphQLRequest(
      query: query,
      operationName: opName as String?,
      variables: (rawVars as Map<String, Object?>?) ?? const {},
    );
    final context = GraphQLContext(
      request: req,
      container: req.container,
      cancellationToken: req.cancellationToken,
    );

    try {
      final result = await _executor.execute(gqlRequest, context);
      return SkeinResponse.json(result.toJson());
    } catch (e) {
      final message =
          config.maskErrors ? 'Internal server error.' : e.toString();
      return _errorResponse(500, message);
    }
  }

  SkeinResponse _errorResponse(int statusCode, String message) {
    return SkeinResponse.json(
      GraphQLResult(
        errors: [
          {'message': message},
        ],
      ).toJson(),
      statusCode: statusCode,
    );
  }
}
