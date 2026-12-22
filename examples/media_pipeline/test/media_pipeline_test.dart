import 'dart:typed_data';

import 'package:skein_image/skein_image.dart';
import 'package:skein_testing/skein_testing.dart';
import 'package:test/test.dart';

import '../bin/server.dart';

Uint8List _validPng1x1() {
  return Uint8List.fromList(const <int>[
    0x89,
    0x50,
    0x4E,
    0x47,
    0x0D,
    0x0A,
    0x1A,
    0x0A,
    0x00,
    0x00,
    0x00,
    0x0D,
    0x49,
    0x48,
    0x44,
    0x52,
    0x00,
    0x00,
    0x00,
    0x01,
    0x00,
    0x00,
    0x00,
    0x01,
    0x08,
    0x02,
    0x00,
    0x00,
    0x00,
    0x90,
    0x77,
    0x53,
    0xDE,
    0x00,
    0x00,
    0x00,
    0x0C,
    0x49,
    0x44,
    0x41,
    0x54,
    0x08,
    0xD7,
    0x63,
    0xF8,
    0xCF,
    0xC0,
    0x00,
    0x00,
    0x03,
    0x01,
    0x01,
    0x00,
    0x18,
    0xDD,
    0x8D,
    0xB0,
    0x00,
    0x00,
    0x00,
    0x00,
    0x49,
    0x45,
    0x4E,
    0x44,
    0xAE,
    0x42,
    0x60,
    0x82,
  ]);
}

void main() {
  for (final workers in const [0, 2]) {
    group('media_pipeline multi-plugin example (workers: $workers)', () {
      test('runs skein_image + skein_hash in parallel on shared Core Worker',
          () async {
        final app = buildMediaPipelineApp(
          workers: workers,
          imageBackend: ImageBackend.dart,
          defaultHashIterations: 200,
        );
        final client = await SkeinTestClient.start(app);
        try {
          final png = _validPng1x1();

          final res = await client.post(
            '/pipeline/process?w=4&h=4&format=png',
            bodyBytes: png,
            headers: const {'x-passphrase': 'secret-passphrase'},
          );
          expect(res.statusCode, 200);
          final body = res.json() as Map<String, Object?>;
          final image = body['image'] as Map<String, Object?>;
          expect(image['width'], 4);
          expect(image['height'], 4);
          expect(image['format'], 'png');
          expect((body['fingerprint'] as String).length, 64);
          expect((body['passphraseHash'] as String).length, 64);
          expect(body['workers'], workers);

          final hashRes = await client.post(
            '/crypto/hash',
            jsonBody: const {
              'password': 'password',
              'salt': 'salt',
              'iterations': 1,
            },
          );
          expect(hashRes.statusCode, 200);
          final hashBody = hashRes.json() as Map<String, Object?>;
          expect(
            hashBody['hex'],
            '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b',
          );

          final metricsRes = await client.get('/metrics/worker');
          expect(metricsRes.statusCode, 200);
          final metrics = metricsRes.json() as Map<String, Object?>;
          expect(metrics['totalCompleted'], 4);
        } finally {
          await client.close();
        }
      });
    });
  }
}
