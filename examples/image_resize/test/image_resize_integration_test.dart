import 'dart:typed_data';

import 'package:image_resize_example/application/resize_use_case.dart';
import '../bin/routes.g.dart';
import 'package:image_resize_example/infrastructure/offloaded_image_processor.dart';
import 'package:skein/skein.dart';
import 'package:skein_image/skein_image.dart';
import 'package:skein_testing/skein_testing.dart';
import 'package:test/test.dart';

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

Future<SkeinApp> _createApp({
  required int workers,
  int maxBytes = 1024 * 1024,
}) async {
  final app = SkeinApp(
    config: SkeinConfig(maxBodyBytes: maxBytes, workers: workers),
  )..use(ImagePlugin(backend: ImageBackend.dart));

  await app.initialize();

  final processor = OffloadedImageProcessor(
    worker: app.worker,
    config: app.container.get<ImageConfig>(),
    maxBytes: maxBytes,
  );
  app.container.registerSingleton<ImageProcessor>(processor);
  app.container.registerSingleton<ResizeImageUseCase>(
    ResizeImageUseCase(processor),
  );
  registerGeneratedRoutes(app);
  return app;
}

void main() {
  for (final workers in const [0, 2]) {
    group('image_resize file-based routes (workers: $workers)', () {
      test('GET / applies root middleware and lists routes', () async {
        final app = await _createApp(workers: workers);
        final client = await SkeinTestClient.start(app);
        try {
          final res = await client.get('/');
          expect(res.statusCode, 200);
          expect(res.header('x-request-id'), isNotNull);
          expect(res.header('x-route-group'), isNull);
          expect((res.json() as Map)['service'], 'skein-image-resize-example');
        } finally {
          await client.close();
        }
      });

      test('POST /images/inspect, /resize, /convert run end-to-end', () async {
        final app = await _createApp(workers: workers);
        final client = await SkeinTestClient.start(app);
        try {
          final png = _validPng1x1();

          final inspect = await client.post('/images/inspect', bodyBytes: png);
          expect(inspect.statusCode, 200);
          expect(inspect.header('x-request-id'), isNotNull);
          expect(inspect.header('x-route-group'), 'images');
          final info = inspect.json() as Map<String, Object?>;
          expect(info['width'], 1);
          expect(info['height'], 1);
          expect(info['format'], 'png');

          final resized = await client.post(
            '/images/resize?w=4&h=4&format=png',
            bodyBytes: png,
          );
          expect(resized.statusCode, 200);
          expect(resized.header('content-type'), 'image/png');
          expect(resized.header('x-image-width'), '4');
          expect(resized.header('x-image-height'), '4');
          expect(resized.bodyBytes, isNotEmpty);

          final converted = await client.post(
            '/images/convert?format=png',
            bodyBytes: png,
          );
          expect(converted.statusCode, 200);
          expect(converted.header('content-type'), 'image/png');
          expect(converted.header('x-image-width'), '1');
          expect(converted.header('x-image-height'), '1');
        } finally {
          await client.close();
        }
      });

      test('translates unknown format to 415 and oversized body to 413',
          () async {
        final app = await _createApp(workers: workers, maxBytes: 16);
        final client = await SkeinTestClient.start(app);
        try {
          final invalid = await client.post(
            '/images/resize?w=4&h=4',
            bodyBytes: Uint8List.fromList(const [1, 2, 3, 4]),
          );
          expect(invalid.statusCode, 415);

          final oversized = await client.post(
            '/images/resize?w=4&h=4',
            bodyBytes: Uint8List(32),
          );
          expect(oversized.statusCode, 413);
        } finally {
          await client.close();
        }
      });
    });
  }
}
