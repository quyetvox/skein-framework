import 'package:skein/skein.dart';

/// `GET /users/:id` handler.
Future<SkeinResponse> get(
  SkeinRequest req, {
  required String id,
}) async {
  return SkeinResponse.json({
    'method': 'GET',
    'route': 'dynamic-id',
    'id': id,
  });
}

/// `PATCH /users/:id` handler.
Future<SkeinResponse> patch(
  SkeinRequest req, {
  required String id,
}) async {
  return SkeinResponse.json({
    'method': 'PATCH',
    'id': id,
  });
}

/// `DELETE /users/:id` handler.
Future<SkeinResponse> delete(
  SkeinRequest req, {
  required String id,
}) async {
  return SkeinResponse.json({
    'method': 'DELETE',
    'id': id,
    'deleted': true,
  });
}
