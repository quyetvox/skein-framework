import 'dart:io';
import 'dart:typed_data';

import 'package:skein/skein.dart';
import 'package:skein_image/skein_image.dart';
import 'package:skein_image/tasks.dart';
import 'package:test/test.dart';

/// Minimal valid 2x2 uncompressed 24-bit PNG generated programmatically.
Uint8List _makeMinimalPng() {
  // 1x1 valid PNG (smallest standard fixture for reliable decoding).
  return Uint8List.fromList(const <int>[
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // signature
    0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, // IHDR len + type
    0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, // 1x1
    0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53, 0xDE, // RGB + CRC
    0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41, 0x54, // IDAT len + type
    0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00, 0x00, // compressed data
    0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D, 0xB0, // Adler32 + CRC
    0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, // IEND len + type
    0xAE, 0x42, 0x60, 0x82, // IEND CRC
  ]);
}

void main() {
  group('skein_image PL-1..PL-10 compliance', () {
    test('PL-1: lib/ has zero imports of dart:isolate', () {
      for (final entity in Directory('lib').listSync(recursive: true)) {
        if (entity is File && entity.path.endsWith('.dart')) {
          final content = entity.readAsStringSync();
          expect(content.contains("import 'dart:isolate'"), isFalse);
          expect(content.contains('package:skein_worker/'), isFalse);
        }
      }
    });

    test('PL-2/PL-10: ImagePlugin only registers ImageConfig per app instance',
        () async {
      final appA = SkeinApp()..use(ImagePlugin(maxPixels: 1000));
      final appB = SkeinApp()..use(ImagePlugin(maxPixels: 5000));
      await appA.initialize();
      await appB.initialize();
      try {
        expect(appA.container.get<ImageConfig>().maxPixels, 1000);
        expect(appB.container.get<ImageConfig>().maxPixels, 5000);
        expect(appA.worker.workers, 0);
      } finally {
        await appA.close();
        await appB.close();
      }
    });

    test('PL-4: wire contract rejects mismatched version', () {
      expect(
        () => ResizedImage.fromWire(const {'v': 999}),
        throwsA(isA<InvalidImageInput>()),
      );
      expect(
        () => ResizeJob.fromWire(const {'v': 999}),
        throwsA(isA<InvalidImageInput>()),
      );
    });

    test('PL-3/PL-8: resizeTask returns wire error data for invalid input', () {
      final out = resizeTask(const <String, Object?>{
        'v': imageWireVersion,
        'bytes': null,
      });
      expect(out['v'], imageWireVersion);
      expect(out['error'], InvalidImageInput.errorCode);
      expect(
        () => ResizedImage.fromWire(out),
        throwsA(isA<InvalidImageInput>()),
      );
    });

    test('PL-3/PL-8: LocalImageProcessor inspects and resizes valid PNG',
        () async {
      final png = _makeMinimalPng();
      final processor = LocalImageProcessor(
        ImageConfig(backend: ImageBackend.dart),
      );
      final info = await processor.inspect(png);
      expect(info.width, 1);
      expect(info.height, 1);
      expect(info.format, ImageFormat.png);

      final resized = await processor.resize(
        png,
        ResizeSpec(width: 4, height: 4, format: ImageFormat.png),
      );
      expect(resized.width, 4);
      expect(resized.height, 4);
      expect(resized.format, ImageFormat.png);
      expect(resized.bytes, isNotEmpty);
    });

    test('resizeTask parity between direct, inline (0), and pool (1)',
        () async {
      final png = _makeMinimalPng();
      final config = ImageConfig(backend: ImageBackend.dart);
      final validWire = ResizeJob(
        bytes: png,
        spec: ResizeSpec(width: 2, height: 2, format: ImageFormat.png),
        config: config,
      ).toWire();

      final direct = ResizedImage.fromWire(resizeTask(validWire));
      expect(direct.width, 2);
      expect(direct.height, 2);

      for (final count in const [0, 1]) {
        final w = Worker(workers: count);
        try {
          final out = ResizedImage.fromWire(
            await w.run(resizeTask, validWire,
                name: 'image.resize', idempotent: true),
          );
          expect(out.width, 2);
          expect(out.height, 2);
        } finally {
          await w.dispose();
        }
      }
    });

    test('ImagePlugin.boot resolves libraryPath from app.config.nativeDir',
        () async {
      final tempDir = Directory.systemTemp.createTempSync('skein_image_boot_');
      try {
        final platformDir = Directory(
          '${tempDir.path}/${NativeLibraryResolver.currentPlatform}',
        )..createSync(recursive: true);
        final libFile = File(
          '${platformDir.path}/${NativeLibraryResolver.fileNameFor('skein_image')}',
        )..writeAsBytesSync(const <int>[1, 2, 3, 4]);

        final app = SkeinApp(
          config: SkeinConfig(nativeDir: tempDir.path),
        )..use(ImagePlugin(backend: ImageBackend.auto));
        await app.initialize();
        try {
          expect(
            app.container.get<ImageConfig>().libraryPath,
            libFile.absolute.path,
          );
        } finally {
          await app.close();
        }
      } finally {
        tempDir.deleteSync(recursive: true);
      }
    });
  });
}
