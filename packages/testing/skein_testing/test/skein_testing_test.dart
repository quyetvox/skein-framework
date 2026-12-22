import 'dart:io';

import 'package:skein/skein.dart';
import 'package:skein_testing/skein_testing.dart';
import 'package:test/test.dart';

void main() {
  test('SkeinTestClient sends JSON requests and parses responses', () async {
    final app = SkeinApp();
    app.router.post('/echo', (req) async {
      final data = await req.readJson();
      return SkeinResponse.json({'echo': data}, statusCode: HttpStatus.created);
    });

    final client = await SkeinTestClient.start(app);
    try {
      final res = await client.post('/echo', jsonBody: {'ok': true});
      expect(res.statusCode, equals(HttpStatus.created));
      expect(res.jsonMap()['echo'], equals({'ok': true}));
      expect(res.header('x-request-id'), isNotNull);
    } finally {
      await client.close();
    }
  });
}
