import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:full_stack_demo/app.dart';
import 'package:skein_testing/skein_testing.dart';
import 'package:skein_webhook/skein_webhook.dart';
import 'package:test/test.dart';

void main() {
  test('full_stack_demo exercises every plugin end-to-end over HTTP/WS',
      () async {
    final tempDir = await Directory.systemTemp.createTemp('skein_full_demo_');
    addTearDown(() => tempDir.delete(recursive: true));

    const webhookSecret = 'demo-webhook-secret';
    final app = await buildFullStackApp(
      dataDir: tempDir,
      webhookSecret: webhookSecret,
    );
    final client = await SkeinTestClient.start(app);

    try {
      // Health & Readiness (covers sqlite, postgres, mysql, mongo probes)
      final health = await client.get('/healthz');
      expect(health.statusCode, 200);
      final ready = await client.get('/readyz');
      expect(ready.statusCode, 200);
      expect(ready.body, contains('sqlite'));
      expect(ready.body, contains('postgres'));
      expect(ready.body, contains('mysql'));
      expect(ready.body, contains('mongo'));

      // OpenAPI & HTML Docs
      final spec = await client.get('/openapi.json');
      expect(spec.statusCode, 200);
      expect(spec.jsonMap()['openapi'], '3.1.0');
      final docs = await client.get('/docs');
      expect(docs.statusCode, 200);
      expect(docs.body, contains('Skein Full-Stack Demo API'));

      // Auth & RBAC
      expect((await client.get('/me')).statusCode, 401);
      final me = await client.get(
        '/me',
        headers: {'authorization': 'Bearer user-token'},
      );
      expect(me.statusCode, 200);
      expect(me.jsonMap()['subject'], 'u-1');
      expect(
        (await client.get(
          '/admin',
          headers: {'authorization': 'Bearer user-token'},
        ))
            .statusCode,
        403,
      );
      expect(
        (await client.get(
          '/admin',
          headers: {'authorization': 'Bearer admin-token'},
        ))
            .statusCode,
        200,
      );

      // Validation + Real SQLite + QueryBuilder
      final invalidNote =
          await client.post('/sqlite/notes', jsonBody: {'title': 'x'});
      expect(invalidNote.statusCode, 400);
      final createdNote = await client.post(
        '/sqlite/notes',
        jsonBody: {'title': "O'Reilly's Note"},
      );
      expect(createdNote.statusCode, 201);
      final notes = await client.get('/sqlite/notes');
      expect(notes.statusCode, 200);
      expect(
        ((notes.jsonMap()['notes'] as List).single as Map)['title'],
        "O'Reilly's Note",
      );

      // Postgres & MySQL with QueryBuilder
      final dialects = await client.get('/sql/dialects');
      expect(dialects.statusCode, 200);
      expect(
        (dialects.jsonMap()['postgres'] as Map)['sql'],
        'SELECT "id", "email" FROM "users" WHERE "active" = @p0',
      );
      expect(
        (dialects.jsonMap()['mysql'] as Map)['sql'],
        'SELECT `id`, `email` FROM `users` WHERE `active` = ?',
      );

      // MongoDB CRUD
      final mCreate = await client.post(
        '/mongo/docs',
        jsonBody: {'_id': 'm1', 'name': 'hello'},
      );
      expect(mCreate.statusCode, 201);
      final mGet = await client.get('/mongo/docs/m1');
      expect(mGet.statusCode, 200);
      expect(mGet.jsonMap()['name'], 'hello');

      // Vector similarity search
      final vecRes = await client.post(
        '/vectors/search',
        jsonBody: {
          'vector': [1, 0, 0],
          'topK': 2
        },
      );
      expect(vecRes.statusCode, 200);
      final hits = (vecRes.jsonMap()['hits'] as List).cast<Map>();
      expect(hits.first['id'], 'dart');
      expect(hits.first['metric'], 'cosine');

      // GraphQL (valid + introspection blocked)
      final gqlOk = await client.post(
        '/graphql',
        jsonBody: {'query': '{ ping version }'},
      );
      expect(gqlOk.statusCode, 200);
      expect(gqlOk.jsonMap()['data'], {'ping': 'pong', 'version': '1.0.0'});
      final gqlIntro = await client.post(
        '/graphql',
        jsonBody: {'query': '{ __schema { queryType { name } } }'},
      );
      expect(gqlIntro.statusCode, 403);

      // Cache (computed once)
      expect((await client.get('/cache/stats')).jsonMap()['computed'], 1);
      expect((await client.get('/cache/stats')).jsonMap()['computed'], 1);

      // Idempotency (replay + conflict)
      final o1 = await client.post(
        '/orders',
        headers: {'idempotency-key': 'order-key-1'},
        jsonBody: {'amount': 50},
      );
      expect(o1.statusCode, 201);
      final o2 = await client.post(
        '/orders',
        headers: {'idempotency-key': 'order-key-1'},
        jsonBody: {'amount': 50},
      );
      expect(o2.statusCode, 201);
      expect(o2.header('x-idempotency-replayed'), 'true');
      expect(o2.jsonMap()['orderId'], o1.jsonMap()['orderId']);
      final oMismatch = await client.post(
        '/orders',
        headers: {'idempotency-key': 'order-key-1'},
        jsonBody: {'amount': 999},
      );
      expect(oMismatch.statusCode, 409);

      // Real LocalDiskStorage
      final up = await client.post(
        '/files/hello.txt',
        body: 'stored-on-disk',
        headers: {'content-type': 'text/plain'},
      );
      expect(up.statusCode, 201);
      final down = await client.get('/files/hello.txt');
      expect(down.statusCode, 200);
      expect(down.body, 'stored-on-disk');

      // Jobs + Mail + Scheduler
      final jobRes = await client.post(
        '/jobs/welcome',
        jsonBody: {'to': 'dev@example.com'},
      );
      expect(jobRes.statusCode, 202);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      final status = (await client.get('/status')).jsonMap();
      expect(status['processedJobs'], contains('dev@example.com'));
      expect(status['sentMails'], 1);
      expect((status['scheduledTicks'] as int), greaterThanOrEqualTo(1));

      // Webhook HMAC verification
      final payload = utf8.encode('{"event":"paid"}');
      final sig = WebhookSigner.signBytes(
        payload,
        secret: webhookSecret,
      ).toHeaderValue();
      final whOk = await client.post(
        '/webhooks/incoming',
        bodyBytes: payload,
        headers: {'x-signature': sig},
      );
      expect(whOk.statusCode, 200);
      final whBad = await client.post(
        '/webhooks/incoming',
        bodyBytes: payload,
        headers: {'x-signature': 't=1,v1=deadbeef'},
      );
      expect(whBad.statusCode, 401);

      // SSE
      final sse = await client.get('/events');
      expect(sse.statusCode, 200);
      expect(sse.header('content-type'), contains('text/event-stream'));
      expect(sse.body, contains('hello-sse'));

      // WebSocket
      final port = client.port;
      final ws = await WebSocket.connect('ws://127.0.0.1:$port/ws');
      ws.add('ping-ws');
      final reply = await ws.first.timeout(const Duration(seconds: 2));
      expect(reply, 'echo:ping-ws');
      await ws.close();

      // Metrics (Prometheus)
      final metrics = await client.get('/metrics');
      expect(metrics.statusCode, 200);
      expect(metrics.body, contains('skein_http_requests_total'));
    } finally {
      await client.close();
    }
  });
}
