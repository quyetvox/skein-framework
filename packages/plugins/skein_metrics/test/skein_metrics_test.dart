import 'dart:convert';
import 'dart:io';

import 'package:skein/skein.dart';
import 'package:skein_metrics/skein_metrics.dart';
import 'package:test/test.dart';

void main() {
  group('MetricsConfig', () {
    test('rejects invalid configuration', () {
      expect(() => MetricsConfig(path: 'metrics'), throwsArgumentError);
      expect(() => MetricsConfig(maxRouteLabels: 0), throwsArgumentError);
      expect(
          () => MetricsConfig(durationBuckets: const []), throwsArgumentError);
      expect(() => MetricsConfig(durationBuckets: const [0.5, 0.5]),
          throwsArgumentError);
      expect(() => MetricsConfig(durationBuckets: const [-1.0]),
          throwsArgumentError);
      expect(() => MetricsConfig(bearerToken: ''), throwsArgumentError);
    });
  });

  group('MetricsRegistry', () {
    test('renders counters, histogram buckets, and escapes label values', () {
      final registry = MetricsRegistry(
        config: MetricsConfig(durationBuckets: const [0.05, 0.2, 1.0]),
      );

      registry.record(
        const RequestMetricsEvent(
          requestId: 'r1',
          method: 'GET',
          path: '/users/123',
          routePattern: '/users/:id',
          statusCode: 200,
          duration: Duration(milliseconds: 25),
        ),
      );
      registry.record(
        const RequestMetricsEvent(
          requestId: 'r2',
          method: 'GET',
          path: '/users/456',
          routePattern: '/users/:id',
          statusCode: 200,
          duration: Duration(milliseconds: 150),
        ),
      );
      registry.record(
        const RequestMetricsEvent(
          requestId: 'r3',
          method: 'GET',
          path: '/missing',
          statusCode: 404,
          duration: Duration(milliseconds: 5),
        ),
      );
      registry.record(
        const RequestMetricsEvent(
          requestId: 'r4',
          method: 'GET',
          path: '/weird',
          routePattern: '/a"b\\c\nd',
          statusCode: 200,
          duration: Duration(milliseconds: 1),
        ),
      );

      final out = registry.renderPrometheus();
      expect(
        out,
        contains(
            'skein_http_requests_total{method="GET",route="/users/:id",status="200"} 2'),
      );
      expect(
        out,
        contains(
            'skein_http_requests_total{method="GET",route="unmatched",status="404"} 1'),
      );
      expect(
        out,
        contains(
            r'skein_http_requests_total{method="GET",route="/a\"b\\c\nd",status="200"} 1'),
      );
      expect(
        out,
        contains(
            'skein_http_request_duration_seconds_bucket{method="GET",route="/users/:id",le="0.05"} 1'),
      );
      expect(
        out,
        contains(
            'skein_http_request_duration_seconds_bucket{method="GET",route="/users/:id",le="0.2"} 2'),
      );
      expect(
        out,
        contains(
            'skein_http_request_duration_seconds_bucket{method="GET",route="/users/:id",le="+Inf"} 2'),
      );
      expect(
        out,
        contains(
            'skein_http_request_duration_seconds_count{method="GET",route="/users/:id"} 2'),
      );
    });

    test('bounds route label cardinality with overflow bucket', () {
      const limit = 10;
      final registry = MetricsRegistry(
        config: MetricsConfig(maxRouteLabels: limit),
      );

      for (var i = 0; i < 50; i++) {
        registry.record(
          RequestMetricsEvent(
            requestId: 'r-$i',
            method: 'GET',
            path: '/dyn/$i',
            routePattern: '/dyn/$i',
            statusCode: 200,
            duration: const Duration(milliseconds: 1),
          ),
        );
      }

      expect(registry.trackedRouteCount, equals(limit));
      final out = registry.renderPrometheus();
      expect(
        out,
        contains(
            'skein_http_requests_total{method="GET",route="overflow",status="200"} 40'),
      );
    });
  });

  group('MetricsModule integration', () {
    test('exposes /metrics with bearer auth and worker metrics', () async {
      final app = SkeinApp()
        ..use(
          MetricsModule(
            config: MetricsConfig(bearerToken: 'secret-token'),
          ),
        );
      app.router
          .get('/items/:id', (req) => SkeinResponse.text(req.param('id')!));

      final server = await app.start(port: 0);
      final client = HttpClient();
      try {
        Future<HttpClientResponse> get(String path, {String? auth}) async {
          final req = await client.get('127.0.0.1', server.port, path);
          if (auth != null) {
            req.headers.set(HttpHeaders.authorizationHeader, auth);
          }
          return req.close();
        }

        final itemRes = await get('/items/42');
        await itemRes.drain<void>();
        expect(itemRes.statusCode, equals(HttpStatus.ok));

        final unauthRes = await get('/metrics');
        await unauthRes.drain<void>();
        expect(unauthRes.statusCode, equals(HttpStatus.unauthorized));

        final wrongRes = await get('/metrics', auth: 'Bearer wrong');
        await wrongRes.drain<void>();
        expect(wrongRes.statusCode, equals(HttpStatus.unauthorized));

        final okRes = await get('/metrics', auth: 'Bearer secret-token');
        final body = await utf8.decoder.bind(okRes).join();
        expect(okRes.statusCode, equals(HttpStatus.ok));
        expect(okRes.headers.contentType?.mimeType, equals('text/plain'));
        expect(
            body,
            contains(
                'skein_http_requests_total{method="GET",route="/items/:id",status="200"} 1'));
        expect(body, contains('skein_http_in_flight'));
        expect(body, contains('skein_worker_configured 0'));
      } finally {
        client.close(force: true);
        await app.close();
      }
    });

    test('isolates metrics across two SkeinApp instances', () async {
      final app1 = SkeinApp()..use(MetricsModule());
      final app2 = SkeinApp()..use(MetricsModule());
      app1.router.get('/only-one', (_) => SkeinResponse.text('1'));
      app2.router.get('/only-two', (_) => SkeinResponse.text('2'));

      final s1 = await app1.start(port: 0);
      final s2 = await app2.start(port: 0);
      final client = HttpClient();
      try {
        Future<String> getText(int port, String path) async {
          final req = await client.get('127.0.0.1', port, path);
          final res = await req.close();
          return utf8.decoder.bind(res).join();
        }

        await getText(s1.port, '/only-one');
        await getText(s2.port, '/only-two');

        final m1 = await getText(s1.port, '/metrics');
        final m2 = await getText(s2.port, '/metrics');

        expect(m1, contains('/only-one'));
        expect(m1, isNot(contains('/only-two')));
        expect(m2, contains('/only-two'));
        expect(m2, isNot(contains('/only-one')));
      } finally {
        client.close(force: true);
        await app1.close();
        await app2.close();
      }
    });
  });
}
