import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:skein/skein.dart';
import 'package:skein_sse/skein_sse.dart';
import 'package:test/test.dart';

void main() {
  group('SseEvent', () {
    test('encodes single-line, multi-line, and JSON events safely', () {
      final single = SseEvent(
        id: '1',
        event: 'ping',
        retry: const Duration(seconds: 3),
        data: 'hello',
      );
      expect(
        single.encode(),
        equals('id: 1\nevent: ping\nretry: 3000\ndata: hello\n\n'),
      );

      final multi = SseEvent(data: 'line1\r\nline2\nline3');
      expect(
        multi.encode(),
        equals('data: line1\ndata: line2\ndata: line3\n\n'),
      );

      final jsonEvent = SseEvent.json({'ok': true}, event: 'done');
      expect(jsonEvent.encode(), equals('event: done\ndata: {"ok":true}\n\n'));
    });

    test('rejects CR/LF injection in event name and id', () {
      expect(() => SseEvent(data: 'x', event: 'a\nb'), throwsArgumentError);
      expect(() => SseEvent(data: 'x', event: 'a\rb'), throwsArgumentError);
      expect(() => SseEvent(data: 'x', id: '1\n2'), throwsArgumentError);
      expect(() => SseEvent(data: 'x', id: '1\x002'), throwsArgumentError);
      expect(
        () => SseEvent(data: 'x', retry: const Duration(milliseconds: -1)),
        throwsArgumentError,
      );
    });
  });

  group('sseResponse', () {
    test('streams SSE frames over HTTP with expected headers', () async {
      final app = SkeinApp();
      app.router.get('/stream', (req) {
        final stream = Stream<SseEvent>.fromIterable([
          SseEvent(id: '1', event: 'msg', data: 'first'),
          SseEvent.json({'step': 2}, id: '2', event: 'msg'),
        ]);
        return sseResponse(
          stream,
          config: SseConfig(keepAliveInterval: null),
          cancellationToken: req.cancellationToken,
        );
      });

      final server = await app.start(port: 0);
      final client = HttpClient();
      try {
        final req = await client.get('127.0.0.1', server.port, '/stream');
        final res = await req.close();
        final body = await utf8.decoder.bind(res).join();

        expect(res.statusCode, equals(HttpStatus.ok));
        expect(res.headers.contentType?.mimeType, equals('text/event-stream'));
        expect(res.headers.value(HttpHeaders.cacheControlHeader),
            contains('no-cache'));
        expect(res.headers.value('x-accel-buffering'), equals('no'));
        expect(
          body,
          equals(
            'id: 1\nevent: msg\ndata: first\n\n'
            'id: 2\nevent: msg\ndata: {"step":2}\n\n',
          ),
        );
      } finally {
        client.close(force: true);
        await app.close();
      }
    });

    test('enforces maxEvents bound and closes on cancellation', () async {
      final controller = StreamController<SseEvent>();
      final cancelSource = CancellationTokenSource();

      final response = sseResponse(
        controller.stream,
        config: SseConfig(keepAliveInterval: null, maxEvents: 2),
        cancellationToken: cancelSource.token,
      );

      final chunks = <String>[];
      final done =
          response.bodyStream!.transform(utf8.decoder).forEach(chunks.add);

      controller.add(SseEvent(data: '1'));
      controller.add(SseEvent(data: '2'));
      controller.add(SseEvent(data: '3'));
      await done;

      expect(chunks.join(), equals('data: 1\n\ndata: 2\n\n'));
      await controller.close();
      cancelSource.dispose();
    });

    test('emits keep-alive comment frames while idle', () async {
      final controller = StreamController<SseEvent>();
      final cancelSource = CancellationTokenSource();
      final response = sseResponse(
        controller.stream,
        config: SseConfig(keepAliveInterval: const Duration(milliseconds: 20)),
        cancellationToken: cancelSource.token,
      );

      final firstChunk =
          await response.bodyStream!.transform(utf8.decoder).first;
      expect(firstChunk, equals(': keep-alive\n\n'));

      cancelSource.cancel(CancellationReason.serverShutdown);
      await controller.close();
      cancelSource.dispose();
    });
  });
}
