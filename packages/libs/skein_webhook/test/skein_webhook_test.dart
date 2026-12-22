import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:skein_webhook/skein_webhook.dart';
import 'package:test/test.dart';

void main() {
  group('HMAC-SHA256', () {
    test('matches RFC 4231 Test Case 2', () {
      final key = Uint8List.fromList(utf8.encode('Jefe'));
      final data =
          Uint8List.fromList(utf8.encode('what do ya want for nothing?'));
      final hex = bytesToHex(hmacSha256Bytes(key, data));
      expect(
        hex,
        equals(
            '5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843'),
      );
    });

    test('matches SHA-256 empty string vector', () {
      expect(
        bytesToHex(sha256Bytes(Uint8List(0))),
        equals(
            'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855'),
      );
    });
  });

  group('WebhookSigner', () {
    test(
        'round-trips timestamped signature and supports secret rotation header',
        () {
      final now = DateTime.utc(2026, 6, 1, 12, 0, 0);
      final payload = utf8.encode('{"event":"invoice.paid","amount":1000}');
      final sig = WebhookSigner.signBytes(
        payload,
        secret: 'whsec_new',
        timestamp: now,
      );

      expect(
        WebhookSigner.verifyHeader(
          payload,
          headerValue: sig.toHeaderValue(),
          secret: 'whsec_new',
          now: now.add(const Duration(seconds: 30)),
        ),
        isTrue,
      );

      // Rotation header containing both old and valid new v1 signatures
      final rotationHeader =
          't=${sig.timestamp},v1=deadbeef,v1=${sig.signature}';
      expect(
        WebhookSigner.verifyHeader(
          payload,
          headerValue: rotationHeader,
          secret: 'whsec_new',
          now: now,
        ),
        isTrue,
      );

      // Wrong secret
      expect(
        WebhookSigner.verifyHeader(
          payload,
          headerValue: sig.toHeaderValue(),
          secret: 'whsec_wrong',
          now: now,
        ),
        isFalse,
      );

      // Tampered payload
      expect(
        WebhookSigner.verifyHeader(
          utf8.encode('{"event":"invoice.paid","amount":9999}'),
          headerValue: sig.toHeaderValue(),
          secret: 'whsec_new',
          now: now,
        ),
        isFalse,
      );
    });

    test('rejects replayed, future, and malformed timestamp headers', () {
      final now = DateTime.utc(2026, 6, 1, 12, 0, 0);
      final payload = utf8.encode('hello');
      final sig = WebhookSigner.signBytes(payload, secret: 's', timestamp: now);

      // Too old (> 5m)
      expect(
        WebhookSigner.verifyHeader(
          payload,
          headerValue: sig.toHeaderValue(),
          secret: 's',
          now: now.add(const Duration(minutes: 6)),
        ),
        isFalse,
      );

      // Too far in future (> 5m)
      expect(
        WebhookSigner.verifyHeader(
          payload,
          headerValue: sig.toHeaderValue(),
          secret: 's',
          now: now.subtract(const Duration(minutes: 6)),
        ),
        isFalse,
      );

      // Duplicate ambiguous timestamp
      expect(
        WebhookSigner.verifyHeader(
          payload,
          headerValue:
              't=${sig.timestamp},t=${sig.timestamp},v1=${sig.signature}',
          secret: 's',
          now: now,
        ),
        isFalse,
      );

      expect(
        WebhookSigner.verifyHeader(payload,
            headerValue: '', secret: 's', now: now),
        isFalse,
      );
    });

    test('verifies raw sha256= prefixed signatures (GitHub style)', () {
      final payload = utf8.encode('{"action":"opened"}');
      final digest = bytesToHex(
        hmacSha256Bytes(
          Uint8List.fromList(utf8.encode('gh-secret')),
          Uint8List.fromList(payload),
        ),
      );
      expect(
        WebhookSigner.verifyRaw(
          payload,
          headerValue: 'sha256=$digest',
          secret: 'gh-secret',
        ),
        isTrue,
      );
      expect(
        WebhookSigner.verifyRaw(
          payload,
          headerValue: digest,
          secret: 'gh-secret',
        ),
        isFalse,
      );
    });

    test('property: random payloads round-trip and any single-byte flip fails',
        () {
      final rng = Random(42);
      final now = DateTime.utc(2026, 6, 1, 12, 0, 0);

      for (var i = 0; i < 50; i++) {
        final len = rng.nextInt(256) + 1;
        final payload = List<int>.generate(len, (_) => rng.nextInt(256));
        final secret = 'sec-${rng.nextInt(100000)}';
        final sig =
            WebhookSigner.signBytes(payload, secret: secret, timestamp: now);

        expect(
          WebhookSigner.verifyHeader(
            payload,
            headerValue: sig.toHeaderValue(),
            secret: secret,
            now: now,
          ),
          isTrue,
        );

        final flipped = List<int>.of(payload);
        final idx = rng.nextInt(len);
        flipped[idx] ^= 0x01;
        expect(
          WebhookSigner.verifyHeader(
            flipped,
            headerValue: sig.toHeaderValue(),
            secret: secret,
            now: now,
          ),
          isFalse,
        );
      }
    });
  });
}
