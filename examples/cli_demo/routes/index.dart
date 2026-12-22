import 'package:skein/skein.dart';

/// `GET /` — service information.
Future<SkeinResponse> get(SkeinRequest req) async {
  return SkeinResponse.json(const {
    'service': 'cli_demo',
    'status': 'ok',
  });
}
