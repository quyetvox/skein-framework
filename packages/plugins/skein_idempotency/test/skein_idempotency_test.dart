import 'package:skein/skein.dart';
import 'package:skein_idempotency/skein_idempotency.dart';
import 'package:skein_testing/skein_testing.dart';
import 'package:test/test.dart';

void main() {
  test('replays identical POST, rejects payload mismatch, and releases errors',
      () async {
    final store = InMemoryIdempotencyStore();
    var executions = 0;

    final app = SkeinApp()..use(SkeinIdempotencyModule(store: store));
    app.useMiddleware(idempotencyMiddleware(store: store));
    app.router.post('/orders', (req) async {
      final body = await req.readJson() as Map<String, Object?>;
      executions++;
      if (body['fail'] == true) {
        return SkeinResponse.json({'error': 'temp'}, statusCode: 503);
      }
      return SkeinResponse.json({'orderId': executions}, statusCode: 201);
    });

    final client = await SkeinTestClient.start(app);
    try {
      final r1 = await client.post(
        '/orders',
        headers: {'idempotency-key': 'k-1'},
        jsonBody: {'amount': 100},
      );
      expect(r1.statusCode, 201);
      expect(r1.jsonMap()['orderId'], 1);
      expect(r1.header('x-idempotency-replayed'), isNull);

      // Replay returns cached response without re-running handler.
      final r2 = await client.post(
        '/orders',
        headers: {'idempotency-key': 'k-1'},
        jsonBody: {'amount': 100},
      );
      expect(r2.statusCode, 201);
      expect(r2.jsonMap()['orderId'], 1);
      expect(r2.header('x-idempotency-replayed'), 'true');
      expect(executions, 1);

      // Different payload with same key -> 409 Conflict.
      final mismatch = await client.post(
        '/orders',
        headers: {'idempotency-key': 'k-1'},
        jsonBody: {'amount': 999},
      );
      expect(mismatch.statusCode, 409);

      // 5xx releases reservation so retry succeeds.
      final fail = await client.post(
        '/orders',
        headers: {'idempotency-key': 'k-2'},
        jsonBody: {'fail': true},
      );
      expect(fail.statusCode, 503);
      final retry = await client.post(
        '/orders',
        headers: {'idempotency-key': 'k-2'},
        jsonBody: {'fail': true},
      );
      expect(retry.statusCode, 503);
      expect(executions, 3);
    } finally {
      await client.close();
    }
  });
}
