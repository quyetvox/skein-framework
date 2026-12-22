import 'dart:math';

import 'package:skein/skein.dart';
import 'package:skein_rate_limit/skein_rate_limit.dart';
import 'package:skein_testing/skein_testing.dart';
import 'package:test/test.dart';

void main() {
  group('Configuration validation', () {
    test('rejects invalid limit, window, and maxKeys', () {
      expect(
        () => InMemoryRateLimitStore(maxKeys: 0),
        throwsArgumentError,
      );
      expect(
        () => RateLimiter(limit: 0, window: const Duration(seconds: 10)),
        throwsArgumentError,
      );
      expect(
        () => RateLimiter(limit: 5, window: Duration.zero),
        throwsArgumentError,
      );
    });
  });

  group('InMemoryRateLimitStore', () {
    test('allows up to limit, blocks beyond, and resets after window', () {
      var now = DateTime.utc(2026, 12, 21, 12, 0, 0);
      final store = InMemoryRateLimitStore(maxKeys: 10, clock: () => now);

      final d1 = store.check(
        key: 'ip1',
        limit: 2,
        window: const Duration(seconds: 10),
      );
      expect(d1.allowed, isTrue);
      expect(d1.remaining, 1);

      final d2 = store.check(
        key: 'ip1',
        limit: 2,
        window: const Duration(seconds: 10),
      );
      expect(d2.allowed, isTrue);
      expect(d2.remaining, 0);

      final d3 = store.check(
        key: 'ip1',
        limit: 2,
        window: const Duration(seconds: 10),
      );
      expect(d3.allowed, isFalse);
      expect(d3.remaining, 0);
      expect(d3.retryAfter, const Duration(seconds: 10));

      now = now.add(const Duration(seconds: 10));
      final d4 = store.check(
        key: 'ip1',
        limit: 2,
        window: const Duration(seconds: 10),
      );
      expect(d4.allowed, isTrue);
      expect(d4.remaining, 1);
    });

    test('bounds stored keys at maxKeys', () {
      var now = DateTime.utc(2026, 12, 21, 12, 0, 0);
      final store = InMemoryRateLimitStore(maxKeys: 5, clock: () => now);

      for (var i = 0; i < 25; i++) {
        store.check(
          key: 'k$i',
          limit: 3,
          window: const Duration(seconds: 60),
        );
        expect(store.length, lessThanOrEqualTo(5));
      }
      expect(store.length, 5);
    });

    test('property: never exceeds limit within a single window', () {
      final rng = Random(42);
      var now = DateTime.utc(2026, 12, 21, 12, 0, 0);
      final store = InMemoryRateLimitStore(maxKeys: 50, clock: () => now);
      const limit = 4;
      const window = Duration(seconds: 30);

      var allowedInCurrentWindow = 0;
      var windowStart = now;

      for (var i = 0; i < 200; i++) {
        final advance = Duration(seconds: rng.nextInt(8));
        now = now.add(advance);
        if (!now.isBefore(windowStart.add(window))) {
          windowStart = now;
          allowedInCurrentWindow = 0;
        }

        final decision =
            store.check(key: 'client', limit: limit, window: window);
        expect(decision.remaining, inInclusiveRange(0, limit));
        if (decision.allowed) {
          allowedInCurrentWindow += 1;
        }
        expect(allowedInCurrentWindow, lessThanOrEqualTo(limit));
      }
    });
  });

  group('RateLimiter middleware & SkeinApp integration', () {
    test('returns 429 with Problem Details and Retry-After headers', () async {
      var now = DateTime.utc(2026, 12, 21, 12, 0, 0);
      final limiter = RateLimiter(
        limit: 2,
        window: const Duration(seconds: 30),
        store: InMemoryRateLimitStore(clock: () => now),
      );
      final app = SkeinApp()..use(RateLimitPlugin(limiter));
      app.useMiddleware(limiter.middleware);
      app.router.get('/ping', (_) => SkeinResponse.text('pong'));

      final client = await SkeinTestClient.start(app);
      try {
        final r1 = await client.get('/ping');
        expect(r1.statusCode, 200);
        expect(r1.headers['x-ratelimit-limit'], '2');
        expect(r1.headers['x-ratelimit-remaining'], '1');

        final r2 = await client.get('/ping');
        expect(r2.statusCode, 200);
        expect(r2.headers['x-ratelimit-remaining'], '0');

        final r3 = await client.get('/ping');
        expect(r3.statusCode, 429);
        expect(r3.headers['retry-after'], '30');
        expect(r3.headers['x-ratelimit-remaining'], '0');
        expect(
            r3.headers['content-type'], contains('application/problem+json'));

        now = now.add(const Duration(seconds: 30));
        final r4 = await client.get('/ping');
        expect(r4.statusCode, 200);
        expect(r4.headers['x-ratelimit-remaining'], '1');
      } finally {
        await client.close();
      }
    });

    test('ignores X-Forwarded-For by default to prevent spoofing', () async {
      final limiter = RateLimiter(
        limit: 1,
        window: const Duration(seconds: 60),
      );
      final app = SkeinApp()..use(RateLimitPlugin(limiter));
      app.useMiddleware(limiter.middleware);
      app.router.get('/ping', (_) => SkeinResponse.text('pong'));

      final client = await SkeinTestClient.start(app);
      try {
        final r1 = await client.get(
          '/ping',
          headers: {'x-forwarded-for': '203.0.113.1'},
        );
        expect(r1.statusCode, 200);

        final r2 = await client.get(
          '/ping',
          headers: {'x-forwarded-for': '203.0.113.2'},
        );
        expect(r2.statusCode, 429);
      } finally {
        await client.close();
      }
    });

    test('uses X-Forwarded-For only when trustProxyHeaders is true', () async {
      final limiter = RateLimiter(
        limit: 1,
        window: const Duration(seconds: 60),
        trustProxyHeaders: true,
      );
      final app = SkeinApp()..use(RateLimitPlugin(limiter));
      app.useMiddleware(limiter.middleware);
      app.router.get('/ping', (_) => SkeinResponse.text('pong'));

      final client = await SkeinTestClient.start(app);
      try {
        final r1 = await client.get(
          '/ping',
          headers: {'x-forwarded-for': '203.0.113.1, 10.0.0.1'},
        );
        expect(r1.statusCode, 200);

        final r2 = await client.get(
          '/ping',
          headers: {'x-forwarded-for': '203.0.113.2, 10.0.0.1'},
        );
        expect(r2.statusCode, 200);

        final r3 = await client.get(
          '/ping',
          headers: {'x-forwarded-for': '203.0.113.1, 10.0.0.1'},
        );
        expect(r3.statusCode, 429);
      } finally {
        await client.close();
      }
    });

    test('isolates state across two SkeinApp instances', () async {
      final limiterA = RateLimiter(
        limit: 1,
        window: const Duration(seconds: 60),
      );
      final appA = SkeinApp()..use(RateLimitPlugin(limiterA));
      appA.useMiddleware(limiterA.middleware);
      appA.router.get('/ping', (_) => SkeinResponse.text('A'));

      final limiterB = RateLimiter(
        limit: 1,
        window: const Duration(seconds: 60),
      );
      final appB = SkeinApp()..use(RateLimitPlugin(limiterB));
      appB.useMiddleware(limiterB.middleware);
      appB.router.get('/ping', (_) => SkeinResponse.text('B'));

      final clientA = await SkeinTestClient.start(appA);
      final clientB = await SkeinTestClient.start(appB);
      try {
        expect((await clientA.get('/ping')).statusCode, 200);
        expect((await clientA.get('/ping')).statusCode, 429);

        // App B must be unaffected.
        expect((await clientB.get('/ping')).statusCode, 200);
      } finally {
        await clientA.close();
        await clientB.close();
      }
    });
  });
}
