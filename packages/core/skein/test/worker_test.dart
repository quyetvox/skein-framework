import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:skein/skein.dart';
import 'package:test/test.dart';

int _doubleNumber(int value) => value * 2;

Uint8List _invertBytes(Uint8List input) {
  final out = Uint8List(input.length);
  for (var i = 0; i < input.length; i++) {
    out[i] = input[i] ^ 0xFF;
  }
  return out;
}

int _failOnNegative(int value) {
  if (value < 0) {
    throw const FormatException('Value must be non-negative');
  }
  return value + 1;
}

Future<int> _slowTask(int ms) async {
  await Future<void>.delayed(Duration(milliseconds: ms));
  return ms;
}

int _exitIsolateTask(int _) {
  Isolate.current.kill(priority: Isolate.immediate);
  return 0;
}

Future<String> _nestedRunAttempt(int _) async {
  final w = Worker(workers: 0);
  await w.run(_doubleNumber, 2);
  return 'should-not-reach';
}

int _workerLocalValue = 0;
void _initWorkerHook(Object? config) {
  _workerLocalValue = (config as int?) ?? 0;
}

int _readWorkerHookValue(int add) => _workerLocalValue + add;

void main() {
  group('Core Worker', () {
    test('defaults to workers: 0 with zero isolates and clean /readyz',
        () async {
      final app = SkeinApp();
      app.enableHealthEndpoints();
      await app.initialize();
      try {
        expect(app.worker.workers, 0);
        expect(app.worker.isReady, isTrue);
        expect(app.container.get<Worker>(), same(app.worker));

        final report = await app.health.checkReadiness(
          CancellationTokenSource().token,
        );
        // Not marked ready until start(), so check directly after start.
        expect(report.checks.containsKey('worker_pool'), isFalse);
      } finally {
        await app.close();
      }
    });

    test('auto-registers worker_pool readiness check when workers > 0',
        () async {
      final app = SkeinApp(config: const SkeinConfig(workers: 1));
      await app.initialize();
      try {
        expect(app.worker.isStarted, isTrue);
        expect(app.worker.isReady, isTrue);
        app.health.markReady();
        final report = await app.health.checkReadiness(
          CancellationTokenSource().token,
        );
        expect(report.healthy, isTrue);
        expect(report.checks.containsKey('worker_pool'), isTrue);
      } finally {
        await app.close();
      }
    });

    test('lazily starts pool on concurrent first run() calls', () async {
      final worker = Worker(workers: 2);
      try {
        final results = await Future.wait([
          for (var i = 1; i <= 8; i++) worker.run(_doubleNumber, i),
        ]);
        expect(results, [2, 4, 6, 8, 10, 12, 14, 16]);
        expect(worker.isStarted, isTrue);
        expect(worker.metrics.workersReady, 2);
      } finally {
        await worker.dispose();
      }
    });

    test('rejects closures and instance tear-offs in both inline and pool mode',
        () async {
      for (final count in const [0, 1]) {
        final worker = Worker(workers: count);
        try {
          await expectLater(
            () => worker.run((int x) => x + 1, 1),
            throwsA(isA<ArgumentError>()),
          );
        } finally {
          await worker.dispose();
        }
      }
    });

    test('inline and pool parity for values, Uint8List, and errors', () async {
      final input = Uint8List.fromList([0x00, 0x0F, 0xAA, 0xFF]);
      for (final count in const [0, 1]) {
        final worker = Worker(workers: count);
        try {
          expect(await worker.run(_failOnNegative, 41), 42);
          expect(
            await worker.run(_invertBytes, input),
            Uint8List.fromList([0xFF, 0xF0, 0x55, 0x00]),
          );
          await expectLater(
            () => worker.run(_failOnNegative, -1),
            throwsA(isA<TaskFailed>()),
          );
        } finally {
          await worker.dispose();
        }
      }
    });

    test('forbids nested Worker.run inside a worker isolate', () async {
      final worker = Worker(workers: 1);
      try {
        await expectLater(
          () => worker.run(_nestedRunAttempt, 0),
          throwsA(
            isA<TaskFailed>().having(
              (e) => e.message,
              'message',
              contains('Nested Worker.run()'),
            ),
          ),
        );
      } finally {
        await worker.dispose();
      }
    });

    test('runs onWorkerStart hooks before first task', () async {
      final worker = Worker(workers: 1)
        ..onWorkerStart(_initWorkerHook, config: 40);
      try {
        expect(await worker.run(_readWorkerHookValue, 2), 42);
      } finally {
        await worker.dispose();
      }
    });

    test('enforces taskTimeout and respawns worker isolate', () async {
      final worker = Worker(
        workers: 1,
        config: const WorkerConfig(
          taskTimeout: Duration(milliseconds: 120),
          restartBackoff: Duration(milliseconds: 20),
        ),
      );
      try {
        await expectLater(
          () => worker.run(_slowTask, 1000, name: 'slow'),
          throwsA(isA<WorkerTimeout>()),
        );
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(await worker.run(_doubleNumber, 21), 42);
        expect(worker.metrics.totalTaskTimeouts, 1);
        expect(worker.metrics.totalWorkerRestarts, greaterThanOrEqualTo(1));
      } finally {
        await worker.dispose();
      }
    });

    test('enforces maxQueue and throws WorkerOverloaded', () async {
      final worker = Worker(
        workers: 1,
        config: const WorkerConfig(maxQueue: 0),
      );
      try {
        final first = worker.run(_slowTask, 200);
        await expectLater(
          () => worker.run(_slowTask, 10),
          throwsA(isA<WorkerOverloaded>()),
        );
        expect(await first, 200);
        expect(worker.metrics.totalRejected, 1);
      } finally {
        await worker.dispose();
      }
    });

    test('handles worker crash cleanly with WorkerCrashed', () async {
      final worker = Worker(
        workers: 1,
        config: const WorkerConfig(restartBackoff: Duration(milliseconds: 20)),
      );
      try {
        await expectLater(
          () => worker.run(_exitIsolateTask, 0),
          throwsA(isA<WorkerCrashed>()),
        );
      } finally {
        await worker.dispose();
      }
    });

    test('isolates two SkeinApp instances (ADR-003)', () async {
      final appA = SkeinApp(config: const SkeinConfig(workers: 1));
      final appB = SkeinApp(config: const SkeinConfig(workers: 2));
      try {
        expect(appA.worker, isNot(same(appB.worker)));
        appA.router.get('/double', (req) async {
          final n = int.parse(req.query['n'] ?? '0');
          final out = await req.worker.run(_doubleNumber, n);
          return SkeinResponse.json({'result': out});
        });
        await appA.start(port: 0);
        await appB.initialize();

        final client = HttpClient();
        try {
          final req = await client.get(
            '127.0.0.1',
            appA.server!.port,
            '/double?n=21',
          );
          final res = await req.close();
          expect(res.statusCode, 200);
          final body =
              await res.transform(const SystemEncoding().decoder).join();
          expect(body, contains('42'));
        } finally {
          client.close();
        }
      } finally {
        await appA.close();
        await appB.close();
      }
    });

    test('defaultErrorResponse maps WorkerOverloaded->503 and Timeout->504',
        () {
      final overloaded = defaultErrorResponse(
        const WorkerOverloaded(),
        instance: '/work',
        debug: false,
      );
      expect(overloaded.statusCode, 503);

      final timeout = defaultErrorResponse(
        const WorkerTimeout(),
        instance: '/work',
        debug: false,
      );
      expect(timeout.statusCode, 504);
    });

    test('RequestWorker caps timeout by RequestDeadline remaining', () async {
      final pool = Worker(
        workers: 1,
        config: const WorkerConfig(
          taskTimeout: Duration(seconds: 5),
          restartBackoff: Duration(milliseconds: 10),
        ),
      );
      try {
        final deadline = RequestDeadline.fromTimeout(
          const Duration(milliseconds: 80),
        );
        final token = CancellationTokenSource().token;
        final reqWorker = RequestWorker(pool, deadline, token);
        final sw = Stopwatch()..start();
        await expectLater(
          () => reqWorker.run(
            _slowTask,
            500,
            timeout: const Duration(seconds: 5),
          ),
          throwsA(isA<WorkerTimeout>()),
        );
        sw.stop();
        expect(sw.elapsedMilliseconds, lessThan(450));
      } finally {
        await pool.dispose();
      }
    });

    test('RequestWorker rejects immediately when cancelled or expired',
        () async {
      final pool = Worker(workers: 0);
      try {
        final cancelSource = CancellationTokenSource()
          ..cancel(CancellationReason.clientDisconnected);
        final cancelledWorker = RequestWorker(
          pool,
          RequestDeadline.fromTimeout(const Duration(seconds: 5)),
          cancelSource.token,
        );
        await expectLater(
          () => cancelledWorker.run(_doubleNumber, 2),
          throwsA(isA<OperationCancelledException>()),
        );

        final expiredWorker = RequestWorker(
          pool,
          RequestDeadline.fromTimeout(Duration.zero),
          CancellationTokenSource().token,
        );
        await expectLater(
          () => expiredWorker.run(_doubleNumber, 2),
          throwsA(isA<WorkerTimeout>()),
        );
      } finally {
        await pool.dispose();
      }
    });

    test('SkeinRequest.worker throws clear StateError when Worker missing',
        () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final client = HttpClient();
      final completer = Completer<Object?>();
      server.listen((raw) {
        final standalone = SkeinRequest(
          raw: raw,
          container: Container(),
          maxBodyBytes: 1024,
        );
        try {
          standalone.worker;
          completer.complete(null);
        } catch (error) {
          completer.complete(error);
        } finally {
          raw.response.statusCode = 200;
          unawaited(raw.response.close());
        }
      });
      try {
        final req = await client.get('127.0.0.1', server.port, '/');
        final res = await req.close();
        await res.drain<void>();
        final caught = await completer.future;
        expect(caught, isA<StateError>());
        expect(
          caught.toString(),
          contains('No Worker registered in Container'),
        );
      } finally {
        client.close(force: true);
        await server.close(force: true);
      }
    });
  });
}
