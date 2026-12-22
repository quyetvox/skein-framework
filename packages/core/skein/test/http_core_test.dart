import 'dart:convert';
import 'dart:io';

import 'package:skein/skein.dart';
import 'package:test/test.dart';

void main() {
  group('HTTP Core Phase 1', () {
    test('supports route groups, nested groups, and route-level middleware',
        () async {
      final trace = <String>[];
      Middleware tag(String name) => (next) {
            return (req) async {
              trace.add('before:$name');
              final res = await next(req);
              trace.add('after:$name');
              return res.withHeaders({'x-$name': '1'});
            };
          };

      final app = SkeinApp();
      app.useMiddleware(tag('global'));
      app.router.group(
        '/api',
        (api) {
          api.group(
            '/v1',
            (v1) {
              v1.get(
                '/items/:id',
                (req) => SkeinResponse.json({'id': req.param('id')}),
                middleware: [tag('route')],
              );
            },
            middleware: [tag('v1')],
          );
        },
        middleware: [tag('api')],
      );

      final server = await app.start(port: 0);
      final client = HttpClient();
      try {
        final req = await client.getUrl(
          Uri.parse(
              'http://${server.address.host}:${server.port}/api/v1/items/99'),
        );
        final res = await req.close();
        final body = await utf8.decodeStream(res);

        expect(res.statusCode, equals(HttpStatus.ok));
        expect(jsonDecode(body), equals({'id': '99'}));
        expect(
          trace,
          equals([
            'before:global',
            'before:api',
            'before:v1',
            'before:route',
            'after:route',
            'after:v1',
            'after:api',
            'after:global',
          ]),
        );
      } finally {
        client.close(force: true);
        await app.close(force: true);
      }
    });

    test('propagates RequestContext, requestId, ContextKey, and metrics',
        () async {
      const userKey = ContextKey<String>('user');
      final logger = MemoryLogger();
      final events = <RequestMetricsEvent>[];

      final app = SkeinApp(
        config: const SkeinConfig(instanceName: 'core-test'),
        logger: logger,
      );
      app.addRequestObserver(events.add);
      app.useMiddleware((next) {
        return (req) => next(
              req.withContext(req.context.withValue(userKey, 'alice')),
            );
      });
      app.router.get('/me', (req) {
        req.context.logger.info(
          'profile fetched',
          fields: {'user': req.context.get(userKey), 'password': 'secret'},
        );
        return SkeinResponse.json({
          'user': req.context.get(userKey),
          'requestId': req.requestId,
        });
      });

      final server = await app.start(port: 0);
      final client = HttpClient();
      try {
        final req = await client.getUrl(
          Uri.parse('http://${server.address.host}:${server.port}/me'),
        );
        req.headers.set('x-request-id', 'req-12345');
        final res = await req.close();
        final body = jsonDecode(await utf8.decodeStream(res)) as Map;

        expect(res.statusCode, equals(HttpStatus.ok));
        expect(res.headers.value('x-request-id'), equals('req-12345'));
        expect(body['user'], equals('alice'));
        expect(body['requestId'], equals('req-12345'));

        expect(logger.records, hasLength(1));
        final serialized = logger.records.first.toJson();
        expect(serialized['requestId'], equals('req-12345'));
        expect(serialized['instance'], equals('core-test'));
        expect(
          (serialized['fields'] as Map)['password'],
          equals('[REDACTED]'),
        );

        expect(events, hasLength(1));
        expect(events.first.statusCode, equals(HttpStatus.ok));
        expect(events.first.requestId, equals('req-12345'));
      } finally {
        client.close(force: true);
        await app.close(force: true);
      }
    });

    test('maps ValidationException to RFC 9457 Problem Details (422)',
        () async {
      final app = SkeinApp();
      app.router.post('/users', (_) {
        throw ValidationException({
          'email': ['must be a valid email address'],
        });
      });

      final server = await app.start(port: 0);
      final client = HttpClient();
      try {
        final req = await client.postUrl(
          Uri.parse('http://${server.address.host}:${server.port}/users'),
        );
        final res = await req.close();
        final body =
            jsonDecode(await utf8.decodeStream(res)) as Map<String, Object?>;

        expect(res.statusCode, equals(HttpStatus.unprocessableEntity));
        expect(
          res.headers.contentType?.mimeType,
          equals('application/problem+json'),
        );
        expect(body['status'], equals(422));
        expect(body['instance'], equals('/users'));
        expect(
            body['errors'],
            equals({
              'email': ['must be a valid email address']
            }));
      } finally {
        client.close(force: true);
        await app.close(force: true);
      }
    });

    test('enforces CORS preflight, allowed origins, and rejects unsafe config',
        () async {
      expect(
        () => CorsConfig(allowedOrigins: const ['*'], allowCredentials: true),
        throwsArgumentError,
      );

      final app = SkeinApp(
        config: SkeinConfig(
          cors: CorsConfig(
            allowedOrigins: const ['https://app.example.com'],
            allowCredentials: true,
          ),
        ),
      );
      app.router.get('/data', (_) => SkeinResponse.json({'ok': true}));

      final server = await app.start(port: 0);
      final client = HttpClient();
      try {
        // Allowed preflight
        final preflight = await client.openUrl(
          'OPTIONS',
          Uri.parse('http://${server.address.host}:${server.port}/data'),
        );
        preflight.headers.set('origin', 'https://app.example.com');
        preflight.headers.set('access-control-request-method', 'GET');
        final preflightRes = await preflight.close();
        await preflightRes.drain<void>();

        expect(preflightRes.statusCode, equals(HttpStatus.noContent));
        expect(
          preflightRes.headers.value('access-control-allow-origin'),
          equals('https://app.example.com'),
        );
        expect(
          preflightRes.headers.value('access-control-allow-credentials'),
          equals('true'),
        );

        // Disallowed preflight
        final denied = await client.openUrl(
          'OPTIONS',
          Uri.parse('http://${server.address.host}:${server.port}/data'),
        );
        denied.headers.set('origin', 'https://evil.example.com');
        denied.headers.set('access-control-request-method', 'GET');
        final deniedRes = await denied.close();
        await deniedRes.drain<void>();
        expect(deniedRes.statusCode, equals(HttpStatus.forbidden));
      } finally {
        client.close(force: true);
        await app.close(force: true);
      }
    });

    test('supports streaming responses', () async {
      final app = SkeinApp();
      app.router.get('/stream', (_) {
        final stream = Stream<List<int>>.fromIterable([
          utf8.encode('chunk-1\n'),
          utf8.encode('chunk-2\n'),
        ]);
        return SkeinResponse.stream(
          stream,
          headers: {HttpHeaders.contentTypeHeader: 'text/plain; charset=utf-8'},
        );
      });

      final server = await app.start(port: 0);
      final client = HttpClient();
      try {
        final req = await client.getUrl(
          Uri.parse('http://${server.address.host}:${server.port}/stream'),
        );
        final res = await req.close();
        final body = await utf8.decodeStream(res);

        expect(res.statusCode, equals(HttpStatus.ok));
        expect(body, equals('chunk-1\nchunk-2\n'));
      } finally {
        client.close(force: true);
        await app.close(force: true);
      }
    });
  });
}
