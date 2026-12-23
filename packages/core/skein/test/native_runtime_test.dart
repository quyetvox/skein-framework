import 'dart:io';

import 'package:skein/skein.dart';
import 'package:test/test.dart';

void main() {
  group('NativeRuntime error mapping', () {
    test('maps overloaded and shutdown to HTTP 503', () {
      final overloadedResp = defaultErrorResponse(
        const NativeRuntimeOverloaded(),
        instance: '/v1/hash',
        debug: false,
      );
      expect(overloadedResp.statusCode, HttpStatus.serviceUnavailable);

      final shutdownResp = defaultErrorResponse(
        const NativeRuntimeShutdown(),
        instance: '/v1/hash',
        debug: false,
      );
      expect(shutdownResp.statusCode, HttpStatus.serviceUnavailable);
    });

    test('maps timeout to HTTP 504', () {
      final timeoutResp = defaultErrorResponse(
        const NativeRuntimeTimeout(),
        instance: '/v1/hash',
        debug: false,
      );
      expect(timeoutResp.statusCode, HttpStatus.gatewayTimeout);
    });

    test('maps status codes to typed exceptions', () {
      expect(
        nativeRuntimeStatusToException(SkeinRuntimeStatus.errOverloaded),
        isA<NativeRuntimeOverloaded>(),
      );
      expect(
        nativeRuntimeStatusToException(SkeinRuntimeStatus.errTimeout),
        isA<NativeRuntimeTimeout>(),
      );
      expect(
        nativeRuntimeStatusToException(SkeinRuntimeStatus.errShutdown),
        isA<NativeRuntimeShutdown>(),
      );
      expect(
        nativeRuntimeStatusToException(SkeinRuntimeStatus.errInvalidParams),
        isA<StateError>(),
      );
    });
  });

  group('NativeRuntime lifecycle', () {
    test('init/shutdown lifecycle and threadCount when library is built', () {
      final runtime = NativeRuntime.tryLoad();
      if (runtime == null) {
        return;
      }
      final wasStopped = runtime.threadCount == 0;
      runtime.init(maxQueue: 16, threadsOverride: 2);
      expect(runtime.isInitialized, isTrue);
      if (wasStopped) {
        expect(runtime.threadCount, 2);
      } else {
        expect(runtime.threadCount, greaterThanOrEqualTo(1));
      }
      expect(runtime.queueDepth, greaterThanOrEqualTo(0));

      runtime.shutdown(drain: true);
      expect(runtime.isInitialized, isFalse);
      if (wasStopped) {
        expect(runtime.threadCount, 0);
      }
    });
  });
}
