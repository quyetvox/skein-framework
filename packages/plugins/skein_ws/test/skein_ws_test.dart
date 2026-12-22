import 'dart:async';
import 'dart:io';

import 'package:skein/skein.dart';
import 'package:skein_ws/skein_ws.dart';
import 'package:test/test.dart';

void main() {
  group('WebSocketConfig', () {
    test('rejects invalid bounds', () {
      expect(() => WebSocketConfig(maxConnections: 0), throwsArgumentError);
      expect(
          () => WebSocketConfig(maxConnectionsPerIp: 0), throwsArgumentError);
      expect(() => WebSocketConfig(maxMessageBytes: 0), throwsArgumentError);
      expect(() => WebSocketConfig(pingInterval: Duration.zero),
          throwsArgumentError);
      expect(() => WebSocketConfig(idleTimeout: Duration.zero),
          throwsArgumentError);
      expect(
          () => WebSocketConfig(shutdownTimeout: const Duration(seconds: -1)),
          throwsArgumentError);
    });
  });

  group('WebSocketModule', () {
    test('upgrades connection, echoes text, and tracks activeConnections',
        () async {
      final wsModule = WebSocketModule();
      final closed = Completer<int?>();
      final app = SkeinApp()..use(wsModule);
      app.router.get(
        '/ws',
        wsModule.upgrade((conn) {
          conn.onMessage((msg) => conn.sendText('echo:$msg'));
          conn.onClose((code, _) {
            if (!closed.isCompleted) {
              closed.complete(code);
            }
          });
        }),
      );

      final server = await app.start(port: 0);
      WebSocket? client;
      try {
        client = await WebSocket.connect('ws://127.0.0.1:${server.port}/ws');
        expect(wsModule.manager.activeConnections, equals(1));

        client.add('ping');
        expect(await client.first, equals('echo:ping'));

        await client.close(WebSocketStatus.normalClosure);
        client = null;
        expect(await closed.future, equals(WebSocketStatus.normalClosure));
        expect(wsModule.manager.activeConnections, equals(0));
      } finally {
        await client?.close();
        await app.close();
      }
    });

    test(
        'enforces allowedOrigins (CSWSH protection) and rejects non-upgrade requests',
        () async {
      final wsModule = WebSocketModule(
        config: WebSocketConfig(allowedOrigins: {'https://good.example'}),
      );
      final app = SkeinApp()..use(wsModule);
      app.router.get('/ws', wsModule.upgrade((_) {}));

      final server = await app.start(port: 0);
      final httpClient = HttpClient();
      WebSocket? okSocket;
      try {
        final plainReq = await httpClient.get('127.0.0.1', server.port, '/ws');
        final plainRes = await plainReq.close();
        await plainRes.drain<void>();
        expect(plainRes.statusCode, equals(HttpStatus.badRequest));

        await expectLater(
          WebSocket.connect(
            'ws://127.0.0.1:${server.port}/ws',
            headers: {'Origin': 'https://evil.example'},
          ),
          throwsA(isA<WebSocketException>()),
        );

        okSocket = await WebSocket.connect(
          'ws://127.0.0.1:${server.port}/ws',
          headers: {'Origin': 'HTTPS://GOOD.EXAMPLE'},
        );
        expect(wsModule.manager.activeConnections, equals(1));
      } finally {
        await okSocket?.close();
        httpClient.close(force: true);
        await app.close();
      }
    });

    test('enforces maxMessageBytes and closes with 1009 messageTooBig',
        () async {
      final wsModule = WebSocketModule(
        config: WebSocketConfig(maxMessageBytes: 10),
      );
      final app = SkeinApp()..use(wsModule);
      app.router.get('/ws', wsModule.upgrade((_) {}));

      final server = await app.start(port: 0);
      final client =
          await WebSocket.connect('ws://127.0.0.1:${server.port}/ws');
      try {
        client.add('0123456789abcdef');
        await client.drain<void>();
        expect(client.closeCode, equals(WebSocketStatus.messageTooBig));
      } finally {
        await client.close();
        await app.close();
      }
    });

    test('enforces maxConnections and maxConnectionsPerIp', () async {
      final wsModule = WebSocketModule(
        config: WebSocketConfig(
          maxConnections: 2,
          maxConnectionsPerIp: 1,
        ),
      );
      final app = SkeinApp()..use(wsModule);
      app.router.get('/ws', wsModule.upgrade((_) {}));

      final server = await app.start(port: 0);
      final first = await WebSocket.connect('ws://127.0.0.1:${server.port}/ws');
      try {
        expect(wsModule.manager.activeConnections, equals(1));
        await expectLater(
          WebSocket.connect('ws://127.0.0.1:${server.port}/ws'),
          throwsA(isA<WebSocketException>()),
        );
      } finally {
        await first.close();
        await app.close();
      }
    });

    test('closes active connections with 1001 goingAway on app.close()',
        () async {
      final wsModule = WebSocketModule();
      final app = SkeinApp()..use(wsModule);
      app.router.get('/ws', wsModule.upgrade((_) {}));

      final server = await app.start(port: 0);
      final client =
          await WebSocket.connect('ws://127.0.0.1:${server.port}/ws');

      final closeFuture = app.close();
      await client.drain<void>();
      await closeFuture;

      expect(client.closeCode, equals(WebSocketStatus.goingAway));
    });

    test('isolates managers across two SkeinApp instances', () async {
      final ws1 = WebSocketModule();
      final ws2 = WebSocketModule();
      final app1 = SkeinApp()..use(ws1);
      final app2 = SkeinApp()..use(ws2);
      app1.router.get('/ws', ws1.upgrade((_) {}));
      app2.router.get('/ws', ws2.upgrade((_) {}));

      final s1 = await app1.start(port: 0);
      await app2.start(port: 0);
      final client = await WebSocket.connect('ws://127.0.0.1:${s1.port}/ws');
      try {
        expect(ws1.manager.activeConnections, equals(1));
        expect(ws2.manager.activeConnections, equals(0));
      } finally {
        await client.close();
        await app1.close();
        await app2.close();
      }
    });
  });
}
