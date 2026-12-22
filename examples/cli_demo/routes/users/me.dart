import 'package:skein/skein.dart';

/// `GET /users/me` — static route that must match before `/users/:id`.
Future<SkeinResponse> get(SkeinRequest req) async {
  return SkeinResponse.json(const {
    'route': 'static-me',
    'user': {'id': 'me', 'role': 'current'},
  });
}
