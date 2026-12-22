import 'package:skein/skein.dart';

/// `GET /users` handler.
Future<SkeinResponse> get(SkeinRequest req) async {
  return SkeinResponse.json(const {
    'method': 'GET',
    'path': '/users',
  });
}

/// `POST /users` handler.
Future<SkeinResponse> post(SkeinRequest req) async {
  return SkeinResponse.json(const {
    'method': 'POST',
    'path': '/users',
  });
}
