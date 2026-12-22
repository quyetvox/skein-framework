import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:skein/skein.dart';
import 'package:skein_hash/skein_hash.dart';
import 'package:test/test.dart';

void main() {
  group('skein_hash', () {
    test('PL-1: lib/ has zero imports of dart:isolate', () {
      for (final entity in Directory('lib').listSync(recursive: true)) {
        if (entity is File && entity.path.endsWith('.dart')) {
          final content = entity.readAsStringSync();
          expect(content.contains("import 'dart:isolate'"), isFalse);
        }
      }
    });

    test('SHA-256 matches FIPS 180-4 test vector for "abc"', () {
      final digest = sha256DigestTask(<String, Object?>{
        'v': hashWireVersion,
        'bytes': Uint8List.fromList(utf8.encode('abc')),
      });
      expect(
        digest['hex'],
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
    });

    test('PBKDF2-HMAC-SHA256 matches RFC 7914 / standard test vector (c=1)',
        () {
      final out = pbkdf2HashTask(const <String, Object?>{
        'v': hashWireVersion,
        'password': 'password',
        'salt': 'salt',
        'iterations': 1,
        'maxIterations': 1000,
      });
      expect(
        out['hex'],
        '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b',
      );
    });

    test('PBKDF2 enforces maxIterations limit', () {
      final out = pbkdf2HashTask(const <String, Object?>{
        'v': hashWireVersion,
        'password': 'secret',
        'salt': 'salt',
        'iterations': 99999,
        'maxIterations': 1000,
      });
      expect(out['error'], 'limit_exceeded');
    });

    test('HashPlugin registers per-app HashConfig and runs on Core Worker',
        () async {
      final app = SkeinApp(config: const SkeinConfig(workers: 1))
        ..use(HashPlugin(defaultIterations: 500));
      await app.initialize();
      try {
        expect(app.container.get<HashConfig>().defaultIterations, 500);
        final out = await app.worker.run(
          pbkdf2HashTask,
          const <String, Object?>{
            'v': hashWireVersion,
            'password': 'demo-password',
            'salt': 'demo-salt',
            'iterations': 500,
            'maxIterations': 1000,
          },
        );
        expect(out['algorithm'], 'pbkdf2-sha256');
        expect((out['hex'] as String).length, 64);
      } finally {
        await app.close();
      }
    });

    test('typed DTOs round-trip SHA-256, PBKDF2, and HashError', () {
      const config = HashConfig(defaultIterations: 2, maxIterations: 10);
      final shaWire = sha256DigestTask(
        Sha256Job(
          bytes: Uint8List.fromList(utf8.encode('abc')),
          config: config,
        ).toWire(),
      );
      final shaResult = DigestResult.fromWire(shaWire);
      expect(shaResult.algorithm, 'sha256');
      expect(shaResult.bytesLen, 3);
      expect(
        shaResult.hex,
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );

      final pbkdf2Wire = pbkdf2HashTask(
        const Pbkdf2Job(
          password: 'password',
          salt: 'salt',
          iterations: 1,
          config: config,
        ).toWire(),
      );
      final pbkdf2Result = DigestResult.fromWire(pbkdf2Wire);
      expect(pbkdf2Result.algorithm, 'pbkdf2-sha256');
      expect(pbkdf2Result.iterations, 1);
      expect(
        pbkdf2Result.hex,
        '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b',
      );

      final limitWire = pbkdf2HashTask(
        const Pbkdf2Job(
          password: 'password',
          salt: 'salt',
          iterations: 99,
          config: config,
        ).toWire(),
      );
      expect(
        () => DigestResult.fromWire(limitWire),
        throwsA(isA<HashLimitExceeded>()),
      );
      expect(
        () => DigestResult.fromWire(const {'v': 999}),
        throwsA(isA<HashVersionMismatch>()),
      );
    });

    test('Rust FFI backend matches Pure Dart bit-for-bit', () {
      final native = NativeHashBindings.tryLoad();
      expect(native, isNotNull,
          reason: 'Build native lib via tool/build_native.sh');

      for (final input in ['', 'abc', 'correct-horse-battery-staple' * 10]) {
        final bytes = Uint8List.fromList(utf8.encode(input));
        final dartOut = sha256DigestTask(<String, Object?>{
          'v': hashWireVersion,
          'bytes': bytes,
          'backend': 'dart',
        });
        final nativeOut = sha256DigestTask(<String, Object?>{
          'v': hashWireVersion,
          'bytes': bytes,
          'backend': 'native',
        });
        expect(dartOut['backend'], 'dart');
        expect(nativeOut['backend'], 'native');
        expect(nativeOut['hex'], dartOut['hex']);
      }

      for (final iters in [1, 2, 1000]) {
        final dartOut = pbkdf2HashTask(<String, Object?>{
          'v': hashWireVersion,
          'password': 'password',
          'salt': 'skein-salt',
          'iterations': iters,
          'maxIterations': 10000,
          'backend': 'dart',
        });
        final nativeOut = pbkdf2HashTask(<String, Object?>{
          'v': hashWireVersion,
          'password': 'password',
          'salt': 'skein-salt',
          'iterations': iters,
          'maxIterations': 10000,
          'backend': 'native',
        });
        expect(dartOut['backend'], 'dart');
        expect(nativeOut['backend'], 'native');
        expect(nativeOut['hex'], dartOut['hex']);
      }
    });

    test('backend=native throws when libraryPath does not exist', () {
      expect(
        () => sha256DigestTask(<String, Object?>{
          'v': hashWireVersion,
          'bytes': Uint8List.fromList(utf8.encode('abc')),
          'backend': 'native',
          'libraryPath': '/nonexistent/libskein_hash_native.dylib',
        }),
        throwsA(isA<StateError>()),
      );
    });
  });
}
