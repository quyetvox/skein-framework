/// Metadata describing a single HTTP operation in an OpenAPI 3.1 document.
class OpenApiOperation {
  /// Creates an [OpenApiOperation].
  OpenApiOperation({
    required String method,
    required this.path,
    required this.summary,
    this.description,
    List<String> tags = const [],
    List<Map<String, Object?>> parameters = const [],
    Map<String, Object?>? requestBodySchema,
    Map<int, String> responses = const {200: 'OK'},
    this.requiresAuth = false,
  })  : method = method.toLowerCase(),
        tags = List.unmodifiable(tags),
        parameters = List.unmodifiable(parameters),
        responses = Map.unmodifiable(responses),
        requestBodySchema = requestBodySchema == null
            ? null
            : Map.unmodifiable(requestBodySchema) {
    if (!path.startsWith('/')) {
      throw ArgumentError.value(path, 'path', 'Must start with "/".');
    }
    if (method.trim().isEmpty) {
      throw ArgumentError.value(method, 'method', 'Must not be empty.');
    }
  }

  /// Lowercase HTTP method (`get`, `post`, `put`, `patch`, `delete`).
  final String method;

  /// OpenAPI path template (for example `/items/{id}`).
  final String path;

  /// Short human-readable summary.
  final String summary;

  /// Optional longer description.
  final String? description;

  /// Grouping tags.
  final List<String> tags;

  /// OpenAPI parameter objects.
  final List<Map<String, Object?>> parameters;

  /// Optional JSON Schema describing the `application/json` request body.
  final Map<String, Object?>? requestBodySchema;

  /// Response status code descriptions.
  final Map<int, String> responses;

  /// Marks the operation as requiring bearer authentication.
  final bool requiresAuth;

  /// Converts this operation to an OpenAPI Operation Object.
  Map<String, Object?> toJson() => <String, Object?>{
        'summary': summary,
        if (description != null) 'description': description,
        if (tags.isNotEmpty) 'tags': tags,
        if (parameters.isNotEmpty) 'parameters': parameters,
        if (requestBodySchema != null)
          'requestBody': {
            'required': true,
            'content': {
              'application/json': {'schema': requestBodySchema},
            },
          },
        if (requiresAuth)
          'security': [
            {'bearerAuth': <Object?>[]},
          ],
        'responses': {
          for (final entry in responses.entries)
            '${entry.key}': {'description': entry.value},
        },
      };
}

/// Mutable builder producing a valid OpenAPI 3.1 JSON document.
class OpenApiDocument {
  /// Creates an [OpenApiDocument].
  OpenApiDocument({
    required this.title,
    required this.version,
    this.description,
    this.enableBearerAuth = false,
  });

  /// API title.
  final String title;

  /// API version string.
  final String version;

  /// Optional API description.
  final String? description;

  /// Whether to emit `components.securitySchemes.bearerAuth`.
  final bool enableBearerAuth;

  final List<OpenApiOperation> _operations = [];

  /// Registered operations.
  List<OpenApiOperation> get operations => List.unmodifiable(_operations);

  /// Registers an [operation].
  void add(OpenApiOperation operation) {
    _operations.add(operation);
  }

  /// Shorthand to register a `GET` operation.
  void get(
    String path, {
    required String summary,
    List<String> tags = const [],
    List<Map<String, Object?>> parameters = const [],
    Map<int, String> responses = const {200: 'OK'},
    bool requiresAuth = false,
  }) =>
      add(OpenApiOperation(
        method: 'get',
        path: path,
        summary: summary,
        tags: tags,
        parameters: parameters,
        responses: responses,
        requiresAuth: requiresAuth,
      ));

  /// Shorthand to register a `POST` operation.
  void post(
    String path, {
    required String summary,
    List<String> tags = const [],
    Map<String, Object?>? requestBodySchema,
    Map<int, String> responses = const {200: 'OK'},
    bool requiresAuth = false,
  }) =>
      add(OpenApiOperation(
        method: 'post',
        path: path,
        summary: summary,
        tags: tags,
        requestBodySchema: requestBodySchema,
        responses: responses,
        requiresAuth: requiresAuth,
      ));

  /// Compiles this document to an OpenAPI `3.1.0` JSON-encodable map.
  Map<String, Object?> toJson() {
    final paths = <String, Map<String, Object?>>{};
    for (final op in _operations) {
      paths.putIfAbsent(op.path, () => <String, Object?>{})[op.method] =
          op.toJson();
    }

    return <String, Object?>{
      'openapi': '3.1.0',
      'info': <String, Object?>{
        'title': title,
        'version': version,
        if (description != null) 'description': description,
      },
      'paths': paths,
      if (enableBearerAuth)
        'components': {
          'securitySchemes': {
            'bearerAuth': {
              'type': 'http',
              'scheme': 'bearer',
            },
          },
        },
    };
  }
}
