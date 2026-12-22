import 'dart:convert';
import 'dart:io';

import 'package:skein/skein.dart';
import 'package:test/test.dart';

void main() {
  group('RequestMetricsEvent.routePattern', () {
    test(
        'populates matched pattern for static, parameterized, grouped routes, and null for unmatched',
        () async {
      final events = <RequestMetricsEvent>[];
      final app = SkeinApp()..addRequestObserver(events.add);

      app.router.get('/', (_) => SkeinResponse.text('home'));
      app.router.get(
          '/users/:id', (req) => SkeinResponse.json({'id': req.param('id')}));
      app.router.group('/api/v1', (api) {
        api.get('/items/:itemId',
            (req) => SkeinResponse.json({'itemId': req.param('itemId')}));
      });

      final server = await app.start(port: 0);
      final client = HttpClient();
      try {
        Future<int> get(String path) async {
          final req = await client.get('127.0.0.1', server.port, path);
          final res = await req.close();
          await res.drain<void>();
          return res.statusCode;
        }

        Future<int> post(String path) async {
          final req = await client.post('127.0.0.1', server.port, path);
          final res = await req.close();
          await res.drain<void>();
          return res.statusCode;
        }

        expect(await get('/'), equals(HttpStatus.ok));
        expect(await get('/users/42'), equals(HttpStatus.ok));
        expect(await get('/api/v1/items/abc-99'), equals(HttpStatus.ok));
        expect(await get('/missing/path'), equals(HttpStatus.notFound));
        expect(await post('/users/42'), equals(HttpStatus.methodNotAllowed));

        expect(
            events
                .map((e) => (e.method, e.path, e.routePattern, e.statusCode))
                .toList(),
            [
              ('GET', '/', '/', HttpStatus.ok),
              ('GET', '/users/42', '/users/:id', HttpStatus.ok),
              (
                'GET',
                '/api/v1/items/abc-99',
                '/api/v1/items/:itemId',
                HttpStatus.ok
              ),
              ('GET', '/missing/path', null, HttpStatus.notFound),
              ('POST', '/users/42', null, HttpStatus.methodNotAllowed),
            ]);
      } finally {
        client.close(force: true);
        await app.close();
      }
    });
  });

  group('SkeinResponse.upgraded', () {
    test('isUpgraded flag and withHeaders no-op', () {
      final res = SkeinResponse.upgraded();
      expect(res.isUpgraded, isTrue);
      expect(res.statusCode, equals(HttpStatus.switchingProtocols));
      expect(identical(res.withHeaders({'x-test': '1'}), res), isTrue);
    });

    test(
        'skips _writeResponse so raw WebSocket upgrade succeeds and observer fires',
        () async {
      final events = <RequestMetricsEvent>[];
      final app = SkeinApp()..addRequestObserver(events.add);

      app.router.get('/ws/:room', (req) async {
        final ws = await WebSocketTransformer.upgrade(req.raw);
        ws.listen((data) {
          ws.add('echo:$data');
        });
        return SkeinResponse.upgraded();
      });

      final server = await app.start(port: 0);
      WebSocket? ws;
      try {
        ws =
            await WebSocket.connect('ws://127.0.0.1:${server.port}/ws/general');
        ws.add('hello');
        final reply = await ws.first;
        expect(reply, equals('echo:hello'));

        expect(events, hasLength(1));
        expect(events.single.routePattern, equals('/ws/:room'));
        expect(events.single.statusCode, equals(HttpStatus.switchingProtocols));
        expect(events.single.error, isNull);
      } finally {
        await ws?.close();
        await app.close();
      }
    });

    test(
        'middleware returning upgraded response is preserved without writing headers',
        () async {
      final app = SkeinApp();
      app.useMiddleware((next) => (req) async {
            final res = await next(req);
            return res.withHeaders({'x-after': 'true'});
          });

      app.router.get('/raw-upgrade', (req) async {
        final socket = await req.raw.response.detachSocket(writeHeaders: false);
        socket.write(
          'HTTP/1.1 101 Switching Protocols\r\n'
          'Upgrade: custom\r\n'
          'Connection: Upgrade\r\n\r\n',
        );
        socket.write('raw-ok');
        await socket.flush();
        await socket.close();
        return SkeinResponse.upgraded();
      });

      final server = await app.start(port: 0);
      try {
        final rawSocket = await Socket.connect('127.0.0.1', server.port);
        rawSocket.write(
            'GET /raw-upgrade HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: Upgrade\r\n\r\n');
        await rawSocket.flush();
        final data = await utf8.decoder.bind(rawSocket).join();
        expect(data, contains('101 Switching Protocols'));
        expect(data, contains('raw-ok'));
        rawSocket.destroy();
      } finally {
        await app.close();
      }
    });
  });
}
