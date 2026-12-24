import 'dart:typed_data';

import 'package:skein/skein.dart';
import 'package:skein_image/skein_image.dart';
import 'package:test/test.dart';

Uint8List _makeMinimalPng() {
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
  group('NativeImageLibrary async FFI', () {
    late NativeRuntime? runtime;
    late NativeImageLibrary? imageLib;

    setUp(() {
      runtime = NativeRuntime.tryLoad();
      imageLib = NativeImageLibrary.tryOpen();
      runtime?.init(maxQueue: 64, threadsOverride: 2);
    });

    tearDown(() {
      runtime?.shutdown(drain: true);
    });

    test('async resize matches sync resize and handles concurrency', () async {
      final rt = runtime;
      final lib = imageLib;
      if (rt == null || lib == null || !lib.supportsAsync) {
        return;
      }

      final png = _makeMinimalPng();
      final expected = lib.resizeBytes(
        png,
        targetWidth: 16,
        targetHeight: 16,
        maxTargetWidth: 1024,
        maxTargetHeight: 1024,
        maxPixels: 1000000,
        allowedInputFormats: ImageFormat.png.bit,
        outputFormat: ImageFormat.png,
        quality: 85,
      );

      final results = await Future.wait(
        List.generate(
          6,
          (_) => lib.resizeBytesAsync(
            png,
            runtime: rt,
            targetWidth: 16,
            targetHeight: 16,
            maxTargetWidth: 1024,
            maxTargetHeight: 1024,
            maxPixels: 1000000,
            allowedInputFormats: ImageFormat.png.bit,
            outputFormat: ImageFormat.png,
            quality: 85,
          ),
        ),
      );

      for (final actual in results) {
        expect(actual.width, expected.width);
        expect(actual.height, expected.height);
        expect(actual.bytes, expected.bytes);
      }
    });

    test('expired timeout throws NativeRuntimeTimeout immediately', () async {
      final rt = runtime;
      final lib = imageLib;
      if (rt == null || lib == null || !lib.supportsAsync) {
        return;
      }

      expect(
        () => lib.resizeBytesAsync(
          _makeMinimalPng(),
          runtime: rt,
          targetWidth: 16,
          targetHeight: 16,
          maxTargetWidth: 1024,
          maxTargetHeight: 1024,
          maxPixels: 1000000,
          allowedInputFormats: ImageFormat.png.bit,
          outputFormat: ImageFormat.png,
          quality: 85,
          timeout: const Duration(milliseconds: -1),
        ),
        throwsA(isA<NativeRuntimeTimeout>()),
      );
    });
  });
}
