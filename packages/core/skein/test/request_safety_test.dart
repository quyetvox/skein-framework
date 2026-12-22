import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:skein/skein.dart';
import 'package:test/test.dart';

void main() {
  group('Request safety limits', () {
    test('rejects chunked request body exceeding maxBodyBytes', () async {
      final app = SkeinApp(
        config: const SkeinConfig(maxBodyBytes: 32),
      );
      app.router.post('/upload', (req) async {
        final bytes = await req.readBytes();
        return SkeinResponse.json({'length': bytes.length});
      });

      final server = await app.start(port: 0);
      final client = HttpClient();
      try {
        final req = await client.postUrl(
          Uri.parse('http://${server.address.host}:${server.port}/upload'),
        );
        // Send without Content-Length (chunked transfer encoding).
        req.headers.chunkedTransferEncoding = true;
        req.write('a' * 20);
        await req.flush();
        req.write('b' * 20);
        final res = await req.close();
        final body = await utf8.decodeStream(res);

        expect(res.statusCode, equals(HttpStatus.requestEntityTooLarge));
        expect(
          res.headers.contentType?.mimeType,
          equals('application/problem+json'),
        );
        final decoded = jsonDecode(body) as Map<String, Object?>;
        expect(decoded['status'], equals(HttpStatus.requestEntityTooLarge));
        expect(decoded['title'], equals('Payload Too Large'));
      } finally {
        client.close(force: true);
        await app.close(force: true);
      }
    });

    test('enforces slow bodyReadTimeout against trickling client', () async {
      final app = SkeinApp(
        config: const SkeinConfig(
          bodyReadTimeout: Duration(milliseconds: 120),
          requestTimeout: Duration(seconds: 5),
        ),
      );
      app.router.post('/slow', (req) async {
        await req.readText();
        return SkeinResponse.text('ok');
      });

      final server = await app.start(port: 0);
      Socket? socket;
      try {
        socket = await Socket.connect(server.address, server.port);
        // Send headers declaring 100 bytes, but send only 5 bytes and stall.
        socket.write(
          'POST /slow HTTP/1.1\r\n'
          'Host: localhost\r\n'
          'Content-Length: 100\r\n'
          'Connection: close\r\n'
          '\r\n'
          'hello',
        );
        await socket.flush();

        final rawResponse = await utf8.decoder
            .bind(socket)
            .join()
            .timeout(const Duration(seconds: 3));

        expect(rawResponse, contains('HTTP/1.1 408'));
        expect(rawResponse, contains('application/problem+json'));
      } finally {
        await socket?.close();
        await app.close(force: true);
      }
    });

    test('cancels request token on handler timeout and returns 408', () async {
      final cancelled = Completer<CancellationReason>();
      final app = SkeinApp(
        config: const SkeinConfig(
          requestTimeout: Duration(milliseconds: 100),
        ),
      );
      app.router.get('/hang', (req) async {
        req.cancellationToken.onCancel((reason) {
          if (!cancelled.isCompleted) {
            cancelled.complete(reason);
          }
        });
        await Future<void>.delayed(const Duration(seconds: 2));
        return SkeinResponse.text('never');
      });

      final server = await app.start(port: 0);
      final client = HttpClient();
      try {
        final req = await client.getUrl(
          Uri.parse('http://${server.address.host}:${server.port}/hang'),
        );
        final res = await req.close();
        final body = await utf8.decodeStream(res);

        expect(res.statusCode, equals(HttpStatus.requestTimeout));
        expect(
          await cancelled.future.timeout(const Duration(seconds: 1)),
          equals(CancellationReason.timeout),
        );
        final json = jsonDecode(body) as Map<String, Object?>;
        expect(json['status'], equals(HttpStatus.requestTimeout));
      } finally {
        client.close(force: true);
        await app.close(force: true);
      }
    });

    test('masks internal error details when debug is false', () async {
      final app = SkeinApp(config: const SkeinConfig(debug: false));
      app.router.get('/boom', (_) {
        throw StateError('super-secret-db-password-leak');
      });

      final server = await app.start(port: 0);
      final client = HttpClient();
      try {
        final req = await client.getUrl(
          Uri.parse('http://${server.address.host}:${server.port}/boom'),
        );
        final res = await req.close();
        final body = await utf8.decodeStream(res);

        expect(res.statusCode, equals(HttpStatus.internalServerError));
        expect(body, isNot(contains('super-secret-db-password-leak')));
        final json = jsonDecode(body) as Map<String, Object?>;
        expect(json['title'], equals('Internal Server Error'));
        expect(json['detail'], equals('An unexpected error occurred.'));
      } finally {
        client.close(force: true);
        await app.close(force: true);
      }
    });
  });
}
