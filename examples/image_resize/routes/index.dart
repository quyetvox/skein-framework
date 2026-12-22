import 'package:skein/skein.dart';

/// `GET /` — service information.
Future<SkeinResponse> get(SkeinRequest req) async {
  return SkeinResponse.json(const {
    'service': 'skein-image-resize-example',
    'routes': [
      'GET /',
      'POST /images/resize?w=800&h=600&format=webp&q=80',
      'POST /images/convert?format=png&q=85',
      'POST /images/inspect',
    ],
  });
}
