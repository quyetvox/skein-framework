import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:skein/skein.dart';
import 'package:test/test.dart';

void main() {
  group('EnvConfig validation', () {
    test('collects missing and invalid environment variables at startup', () {
      final env = EnvConfig({
        'PORT': 'not-a-number',
        'DEBUG': 'maybe',
      });
      env.requireString('DATABASE_URL');
      env.optionalInt('PORT', defaultValue: 8080, min: 1, max: 65535);
      env.optionalBool('DEBUG', defaultValue: false);

      expect(
        env.throwIfInvalid,
        throwsA(
          isA<ConfigValidationException>().having(
            (e) => e.errors.length,
            'error count',
            equals(3),
          ),
        ),
      );
    });

    test('parses valid environment variables cleanly', () {
      final env = EnvConfig({
        'APP_NAME': 'orders',
        'PORT': '9000',
        'DEBUG': 'true',
        'REQUEST_TIMEOUT_SECONDS': '45',
      });

      final name = env.requireString('APP_NAME');
      final port = env.optionalInt('PORT', defaultValue: 8080);
      final debug = env.optionalBool('DEBUG');
      final timeout = env.optionalDurationSeconds(
        'REQUEST_TIMEOUT_SECONDS',
        defaultValue: const Duration(seconds: 30),
      );
      env.throwIfInvalid();

      expect(name, equals('orders'));
      expect(port, equals(9000));
      expect(debug, isTrue);
      expect(timeout, equals(const Duration(seconds: 45)));
    });
  });

  group('Health, readiness, and graceful shutdown', () {
    test('reports liveness and readiness checks and transitions on failure',
        () async {
      var dbHealthy = true;
      final app = SkeinApp()..enableHealthEndpoints();
      app.health.registerReadinessCheck(
        'db',
        (_) => dbHealthy
            ? const HealthCheckResult.ok('connected')
            : const HealthCheckResult.failed('connection refused'),
      );

      final server = await app.start(port: 0);
      final client = HttpClient();
      try {
        final liveReq = await client.getUrl(
          Uri.parse('http://${server.address.host}:${server.port}/healthz'),
        );
        final liveRes = await liveReq.close();
        await liveRes.drain<void>();
        expect(liveRes.statusCode, equals(HttpStatus.ok));

        final readyReq = await client.getUrl(
          Uri.parse('http://${server.address.host}:${server.port}/readyz'),
        );
        final readyRes = await readyReq.close();
        final readyBody = jsonDecode(await utf8.decodeStream(readyRes))
            as Map<String, Object?>;
        expect(readyRes.statusCode, equals(HttpStatus.ok));
        expect(readyBody['status'], equals('ok'));

        dbHealthy = false;
        final failReq = await client.getUrl(
          Uri.parse('http://${server.address.host}:${server.port}/readyz'),
        );
        final failRes = await failReq.close();
        await failRes.drain<void>();
        expect(failRes.statusCode, equals(HttpStatus.serviceUnavailable));
      } finally {
        client.close(force: true);
        await app.close(force: true);
      }
    });

    test('drains in-flight requests within grace period during close()',
        () async {
      final requestEntered = Completer<void>();
      final releaseHandler = Completer<void>();
      final app = SkeinApp();
      app.router.get('/work', (_) async {
        requestEntered.complete();
        await releaseHandler.future;
        return SkeinResponse.text('completed');
      });

      final server = await app.start(port: 0);
      final client = HttpClient();
      try {
        final responseFuture = client
            .getUrl(
              Uri.parse('http://${server.address.host}:${server.port}/work'),
            )
            .then((req) => req.close())
            .then(
                (res) async => (res.statusCode, await utf8.decodeStream(res)));

        await requestEntered.future;
        expect(app.inFlightRequests, equals(1));

        // Start graceful shutdown while request is in flight.
        final shutdownFuture =
            app.close(gracePeriod: const Duration(seconds: 2));
        expect(app.health.isReady, isFalse);

        // Allow in-flight request to finish.
        releaseHandler.complete();

        final (status, body) = await responseFuture;
        await shutdownFuture;

        expect(status, equals(HttpStatus.ok));
        expect(body, equals('completed'));
        expect(app.inFlightRequests, equals(0));
      } finally {
        client.close(force: true);
      }
    });

    test('cancels in-flight tokens when shutdown grace period expires',
        () async {
      final requestEntered = Completer<void>();
      final cancelled = Completer<CancellationReason>();

      final app = SkeinApp();
      app.router.get('/stuck', (req) async {
        requestEntered.complete();
        req.cancellationToken.onCancel((reason) {
          if (!cancelled.isCompleted) {
            cancelled.complete(reason);
          }
        });
        await req.cancellationToken.whenCancelled;
        return SkeinResponse.text('cancelled');
      });

      final server = await app.start(port: 0);
      final client = HttpClient();
      try {
        unawaited(
          client
              .getUrl(
                Uri.parse('http://${server.address.host}:${server.port}/stuck'),
              )
              .then((req) => req.close())
              .then((res) => res.drain<void>())
              .catchError((_) {}),
        );

        await requestEntered.future;
        await app.close(gracePeriod: const Duration(milliseconds: 80));

        expect(
          await cancelled.future.timeout(const Duration(seconds: 1)),
          equals(CancellationReason.serverShutdown),
        );
      } finally {
        client.close(force: true);
      }
    });
  });

  group('Two-instance in-process isolation (ADR-003)', () {
    test('runs two independent SkeinApp instances with zero state leakage',
        () async {
      final loggerA = MemoryLogger();
      final loggerB = MemoryLogger();

      final appA = SkeinApp(
        config: const SkeinConfig(
          instanceName: 'instance-a',
          maxBodyBytes: 16,
        ),
        logger: loggerA,
      );
      appA.container.registerSingleton<String>('service-from-A');
      appA.router.get('/who', (req) {
        req.context.logger.info('handled on A');
        return SkeinResponse.json({
          'instance': 'A',
          'service': req.container.get<String>(),
          'requestId': req.requestId,
        });
      });
      appA.router.get('/only-a', (_) => SkeinResponse.text('only-a'));

      final appB = SkeinApp(
        config: const SkeinConfig(
          instanceName: 'instance-b',
          maxBodyBytes: 1024,
        ),
        logger: loggerB,
      );
      appB.container.registerSingleton<String>('service-from-B');
      appB.router.get('/who', (req) {
        req.context.logger.info('handled on B');
        return SkeinResponse.json({
          'instance': 'B',
          'service': req.container.get<String>(),
          'requestId': req.requestId,
        });
      });

      final serverA = await appA.start(port: 0);
      final serverB = await appB.start(port: 0);
      final client = HttpClient();
      try {
        expect(serverA.port, isNot(equals(serverB.port)));

        Future<Map<String, Object?>> getJson(HttpServer s, String path) async {
          final req = await client
              .getUrl(Uri.parse('http://${s.address.host}:${s.port}$path'));
          final res = await req.close();
          return jsonDecode(await utf8.decodeStream(res))
              as Map<String, Object?>;
        }

        final resA = await getJson(serverA, '/who');
        final resB = await getJson(serverB, '/who');

        expect(resA['instance'], equals('A'));
        expect(resA['service'], equals('service-from-A'));
        expect(resB['instance'], equals('B'));
        expect(resB['service'], equals('service-from-B'));
        expect(resA['requestId'], isNot(equals(resB['requestId'])));

        // Route isolation: /only-a does not exist on B.
        final onlyAOnB = await client.getUrl(
          Uri.parse('http://${serverB.address.host}:${serverB.port}/only-a'),
        );
        final onlyAOnBRes = await onlyAOnB.close();
        await onlyAOnBRes.drain<void>();
        expect(onlyAOnBRes.statusCode, equals(HttpStatus.notFound));

        // Log isolation: each logger only saw its own instance.
        expect(loggerA.records, hasLength(1));
        expect(loggerA.records.first.instanceName, equals('instance-a'));
        expect(loggerB.records, hasLength(1));
        expect(loggerB.records.first.instanceName, equals('instance-b'));

        // Shutdown isolation: closing A does not affect B.
        await appA.close();
        final resBAfterAClose = await getJson(serverB, '/who');
        expect(resBAfterAClose['instance'], equals('B'));
        expect(resBAfterAClose['service'], equals('service-from-B'));
      } finally {
        client.close(force: true);
        await appB.close(force: true);
      }
    });
  });
}
