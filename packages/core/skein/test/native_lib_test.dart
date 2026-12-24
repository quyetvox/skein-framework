import 'dart:io';

import 'package:skein/skein.dart';
import 'package:test/test.dart';

void main() {
  group('NativeLibraryResolver', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('skein_native_test_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('resolves prebuilt library under nativeDir/<platform>/<file>', () {
      final fileName = NativeLibraryResolver.fileNameFor('demo_plugin');
      final platform = NativeLibraryResolver.currentPlatform;
      final libFile = File('${tempDir.path}/$platform/$fileName')
        ..createSync(recursive: true);

      final resolved = NativeLibraryResolver.tryResolve(
        'demo_plugin',
        nativeDir: tempDir.path,
      );
      expect(resolved, libFile.absolute.path);
    });

    test('honors SKEIN_NATIVE_DIR environment variable', () {
      final fileName = NativeLibraryResolver.fileNameFor('crypto_core');
      final libFile = File('${tempDir.path}/$fileName')
        ..createSync(recursive: true);

      final resolved = NativeLibraryResolver.tryResolve(
        'crypto_core',
        environment: {NativeLibraryResolver.nativeDirEnvKey: tempDir.path},
      );
      expect(resolved, libFile.absolute.path);
    });

    test('explicitPath takes highest priority and returns null if missing', () {
      final explicit = File('${tempDir.path}/custom.bin')..createSync();
      expect(
        NativeLibraryResolver.tryResolve(
          'demo',
          explicitPath: explicit.path,
        ),
        explicit.absolute.path,
      );
      expect(
        NativeLibraryResolver.tryResolve(
          'demo',
          explicitPath: '${tempDir.path}/missing.bin',
        ),
        isNull,
      );
    });

    test('resolve throws descriptive StateError when missing', () {
      expect(
        () => NativeLibraryResolver.resolve(
          'nonexistent_plugin_xyz',
          nativeDir: tempDir.path,
        ),
        throwsA(isA<StateError>()),
      );
    });

    test('platformCandidates prefers musl before glibc on Alpine Linux', () {
      expect(
        NativeLibraryResolver.platformCandidates(
          os: 'linux',
          version: '3.5.3 (stable) on "linux_x64"',
          isMusl: true,
        ),
        ['linux-x64-musl', 'linux-x64'],
      );
      expect(
        NativeLibraryResolver.platformCandidates(
          os: 'linux',
          version: '3.5.3 (stable) on "linux_arm64"',
          isMusl: false,
        ),
        ['linux-arm64'],
      );
      expect(
        NativeLibraryResolver.platformFor(
          os: 'linux',
          version: '3.5.3 (stable) on "linux_x64"',
          detectMusl: true,
        ),
        'linux-x64-musl',
      );
    });
  });
}
