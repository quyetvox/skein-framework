import 'dart:async';
import 'dart:math';

import 'package:skein/skein.dart';
import 'package:skein_jobs/skein_jobs.dart';
import 'package:test/test.dart';

void main() {
  group('JobConfig', () {
    test('rejects invalid configuration', () {
      expect(() => JobConfig(pollInterval: Duration.zero), throwsArgumentError);
      expect(() => JobConfig(concurrency: 0), throwsArgumentError);
      expect(() => JobConfig(visibilityTimeout: Duration.zero),
          throwsArgumentError);
      expect(() => JobConfig(maxAttempts: 0), throwsArgumentError);
      expect(
        () => JobConfig(
          baseBackoff: const Duration(seconds: 10),
          maxBackoff: const Duration(seconds: 1),
        ),
        throwsArgumentError,
      );
      expect(() => JobConfig(maxPayloadBytes: 0), throwsArgumentError);
    });
  });

  group('JobRunner', () {
    test('enqueues idempotently, executes, and acks job', () async {
      final store = InMemoryJobStore();
      final runner = JobRunner(
        store: store,
        config: JobConfig(autoStart: false),
      );

      final processed = <String>[];
      runner.register('email.send', (job, _) {
        final payload = job.decodePayload();
        processed.add(payload['to']! as String);
      });

      final id1 = await runner.enqueue(
        'email.send',
        {'to': 'a@example.com'},
        idempotencyKey: 'welcome-1',
      );
      final id2 = await runner.enqueue(
        'email.send',
        {'to': 'a@example.com'},
        idempotencyKey: 'welcome-1',
      );
      expect(id2, equals(id1));
      expect(store.pendingCount, equals(1));

      await runner.pollOnce();
      await Future<void>.delayed(Duration.zero);

      expect(processed, equals(['a@example.com']));
      expect(store.pendingCount, equals(0));
      expect(store.deadLetters, isEmpty);
    });

    test('retries with exponential backoff and moves to DLQ after maxAttempts',
        () async {
      var now = DateTime.utc(2026, 1, 1, 0, 0, 0);
      final store = InMemoryJobStore();
      final runner = JobRunner(
        store: store,
        config: JobConfig(
          autoStart: false,
          maxAttempts: 2,
          baseBackoff: const Duration(seconds: 10),
          maxBackoff: const Duration(minutes: 1),
        ),
        clock: () => now,
        random: Random(0),
      );

      var attempts = 0;
      runner.register('flaky', (_, __) {
        attempts++;
        throw StateError('boom-$attempts');
      });

      await runner.enqueue('flaky', {'x': 1});

      // Attempt 1 fails -> scheduled for retry after ~10s backoff
      await runner.pollOnce();
      await Future<void>.delayed(Duration.zero);
      expect(attempts, equals(1));
      expect(store.pendingCount, equals(1));
      expect(store.deadLetters, isEmpty);

      // Polling immediately before backoff elapses claims nothing
      expect(await runner.pollOnce(), equals(0));

      // Advance clock past backoff -> Attempt 2 fails -> moved to DLQ
      now = now.add(const Duration(seconds: 15));
      await runner.pollOnce();
      await Future<void>.delayed(Duration.zero);
      expect(attempts, equals(2));
      expect(store.pendingCount, equals(0));
      expect(store.deadLetters, hasLength(1));
      expect(store.deadLetters.single.lastError, contains('boom-2'));
    });

    test('rejects payload exceeding maxPayloadBytes', () async {
      final runner = JobRunner(
        store: InMemoryJobStore(),
        config: JobConfig(autoStart: false, maxPayloadBytes: 20),
      );
      expect(
        () => runner.enqueue('big', {'data': 'x' * 50}),
        throwsArgumentError,
      );
    });

    test('reclaims job after visibilityTimeout expires', () async {
      var now = DateTime.utc(2026, 1, 1);
      final store = InMemoryJobStore();

      await store.enqueue(
        name: 'work',
        payloadJson: '{}',
        maxAttempts: 3,
        availableAt: now,
      );

      final firstClaim = await store.claim(
        limit: 1,
        now: now,
        visibilityTimeout: const Duration(seconds: 30),
      );
      expect(firstClaim, hasLength(1));
      expect(firstClaim.single.attempts, equals(1));

      // Still locked before timeout
      expect(
        await store.claim(
          limit: 1,
          now: now.add(const Duration(seconds: 10)),
          visibilityTimeout: const Duration(seconds: 30),
        ),
        isEmpty,
      );

      // Lease expired -> reclaimed
      final secondClaim = await store.claim(
        limit: 1,
        now: now.add(const Duration(seconds: 31)),
        visibilityTimeout: const Duration(seconds: 30),
      );
      expect(secondClaim, hasLength(1));
      expect(secondClaim.single.attempts, equals(2));
    });

    test('moves unknown job handler directly to DLQ', () async {
      final store = InMemoryJobStore();
      final runner = JobRunner(
        store: store,
        config: JobConfig(autoStart: false),
      );
      await runner.enqueue('missing.handler', {});
      await runner.pollOnce();
      await Future<void>.delayed(Duration.zero);

      expect(store.pendingCount, equals(0));
      expect(store.deadLetters, hasLength(1));
      expect(store.deadLetters.single.lastError,
          contains('No handler registered'));
    });

    test('integrates with SkeinApp lifecycle and isolates two instances',
        () async {
      final m1 = JobsModule(
          config: JobConfig(pollInterval: const Duration(milliseconds: 20)));
      final m2 = JobsModule(
          config: JobConfig(pollInterval: const Duration(milliseconds: 20)));
      final done1 = Completer<void>();

      m1.runner.register('ping', (_, __) {
        if (!done1.isCompleted) {
          done1.complete();
        }
      });

      final app1 = SkeinApp()..use(m1);
      final app2 = SkeinApp()..use(m2);
      await app1.initialize();
      await app2.initialize();
      try {
        await m1.runner.enqueue('ping', {});
        await done1.future.timeout(const Duration(seconds: 2));
        expect(m1.runner.isRunning, isTrue);
        expect(m2.runner.isRunning, isTrue);
      } finally {
        await app1.close();
        await app2.close();
      }
      expect(m1.runner.isRunning, isFalse);
      expect(m2.runner.isRunning, isFalse);
    });
  });
}
