import 'dart:convert';
import 'dart:typed_data';

import 'package:skein/skein.dart';
import 'package:skein_hash/skein_hash.dart';
import 'package:test/test.dart';

void main() {
  group('NativeHashBindings async FFI', () {
    late NativeRuntime? runtime;
    late NativeHashBindings? hashBindings;

    setUp(() {
      runtime = NativeRuntime.tryLoad();
      hashBindings = NativeHashBindings.tryLoad();
      runtime?.init(maxQueue: 64, threadsOverride: 2);
    });

    tearDown(() {
      runtime?.shutdown(drain: true);
    });

    test('async PBKDF2 matches sync PBKDF2 and handles concurrency', () async {
      final rt = runtime;
      final bindings = hashBindings;
      if (rt == null || bindings == null || !bindings.supportsAsync) {
        return;
      }

      final password = Uint8List.fromList(utf8.encode('correct-horse-battery'));
      final salt = Uint8List.fromList(utf8.encode('random-salt-1234'));
      const iterations = 10000;

      final expected = bindings.pbkdf2Sha256(
        password: password,
        salt: salt,
        iterations: iterations,
      );

      final results = await Future.wait(
        List.generate(
          8,
          (_) => bindings.pbkdf2Sha256Async(
            runtime: rt,
            password: password,
            salt: salt,
            iterations: iterations,
          ),
        ),
      );

      for (final actual in results) {
        expect(bytesToHex(actual), bytesToHex(expected));
      }
    });

    test('expired timeout throws NativeRuntimeTimeout immediately', () async {
      final rt = runtime;
      final bindings = hashBindings;
      if (rt == null || bindings == null || !bindings.supportsAsync) {
        return;
      }

      expect(
        () => bindings.pbkdf2Sha256Async(
          runtime: rt,
          password: Uint8List.fromList(utf8.encode('pw')),
          salt: Uint8List.fromList(utf8.encode('salt')),
          iterations: 1000,
          timeout: const Duration(milliseconds: -1),
        ),
        throwsA(isA<NativeRuntimeTimeout>()),
      );
    });

    test('submit after shutdown throws NativeRuntimeShutdown', () async {
      final rt = runtime;
      final bindings = hashBindings;
      if (rt == null || bindings == null || !bindings.supportsAsync) {
        return;
      }

      rt.shutdown(drain: true);
      expect(
        () => bindings.pbkdf2Sha256Async(
          runtime: rt,
          password: Uint8List.fromList(utf8.encode('pw')),
          salt: Uint8List.fromList(utf8.encode('salt')),
          iterations: 1000,
        ),
        throwsA(isA<NativeRuntimeShutdown>()),
      );
    });
  });
}
