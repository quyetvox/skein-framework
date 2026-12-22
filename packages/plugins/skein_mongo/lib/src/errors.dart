import 'package:skein/skein.dart';

/// Base exception for MongoDB plugin failures mapped safely for HTTP responses.
class MongoException extends HttpException {
  /// Creates a [MongoException].
  const MongoException({
    required super.statusCode,
    required super.title,
    super.detail,
  });
}

/// Thrown when a MongoDB filter violates safety rules (operator injection,
/// forbidden operators, or excessive nesting depth). Maps to `400 Bad Request`.
class MongoFilterException extends MongoException {
  /// Creates a [MongoFilterException].
  const MongoFilterException(String detail)
      : super(
          statusCode: 400,
          title: 'Invalid Query Filter',
          detail: detail,
        );
}

/// Thrown when the MongoDB client is closed or unavailable. Maps to
/// `503 Service Unavailable`.
class MongoUnavailableException extends ServiceUnavailableException {
  /// Creates a [MongoUnavailableException].
  const MongoUnavailableException([
    super.detail = 'MongoDB unavailable.',
  ]);
}
