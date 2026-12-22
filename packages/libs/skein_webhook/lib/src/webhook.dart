import 'dart:convert';
import 'dart:typed_data';

import 'hmac.dart';

/// Generated webhook signature with Unix timestamp (seconds) and hex HMAC.
class WebhookSignature {
  /// Creates a [WebhookSignature].
  const WebhookSignature({
    required this.timestamp,
    required this.signature,
  });

  /// Unix timestamp in seconds (UTC).
  final int timestamp;

  /// Lowercase hex-encoded HMAC-SHA256 digest.
  final String signature;

  /// Formats as a standard timestamped signature header (`t=<ts>,v1=<hex>`).
  String toHeaderValue() => 't=$timestamp,v1=$signature';
}

/// Pure-Dart HMAC-SHA256 webhook signer and verifier with constant-time
/// comparison, secret-rotation support, and timestamp replay protection.
class WebhookSigner {
  /// Default maximum allowed clock skew / replay window.
  static const Duration defaultTolerance = Duration(minutes: 5);

  /// Signs raw [payload] bytes using `HMAC-SHA256(secret, "<timestamp>.<payload>")`.
  static WebhookSignature signBytes(
    List<int> payload, {
    required String secret,
    DateTime? timestamp,
  }) {
    if (secret.isEmpty) {
      throw ArgumentError.value(secret, 'secret', 'Secret must not be empty.');
    }
    final ts =
        (timestamp ?? DateTime.now().toUtc()).toUtc().millisecondsSinceEpoch ~/
            1000;
    final sig = _computeTimestampedHex(payload, secret: secret, timestamp: ts);
    return WebhookSignature(timestamp: ts, signature: sig);
  }

  /// Signs a UTF-8 [payload] string using `HMAC-SHA256`.
  static WebhookSignature signString(
    String payload, {
    required String secret,
    DateTime? timestamp,
  }) {
    return signBytes(
      utf8.encode(payload),
      secret: secret,
      timestamp: timestamp,
    );
  }

  /// Verifies a timestamped header (`t=<unix>,v1=<hex>[,v1=<hex>...]`) against
  /// raw [payload] bytes.
  ///
  /// Returns `false` if the header is malformed, the timestamp falls outside
  /// [tolerance] relative to [now], or no `v1` signature matches in constant
  /// time.
  static bool verifyHeader(
    List<int> payload, {
    required String headerValue,
    required String secret,
    Duration tolerance = defaultTolerance,
    DateTime? now,
  }) {
    if (secret.isEmpty || headerValue.trim().isEmpty) {
      return false;
    }
    if (tolerance < Duration.zero) {
      throw ArgumentError.value(
        tolerance,
        'tolerance',
        'Tolerance must not be negative.',
      );
    }

    int? timestamp;
    final signatures = <String>[];

    for (final rawPart in headerValue.split(',')) {
      final part = rawPart.trim();
      final eq = part.indexOf('=');
      if (eq <= 0 || eq >= part.length - 1) {
        continue;
      }
      final key = part.substring(0, eq).trim();
      final value = part.substring(eq + 1).trim();
      if (key == 't') {
        if (timestamp != null) {
          return false; // Ambiguous duplicate timestamp.
        }
        timestamp = int.tryParse(value);
        if (timestamp == null) {
          return false;
        }
      } else if (key == 'v1' && value.isNotEmpty) {
        signatures.add(value.toLowerCase());
      }
    }

    if (timestamp == null || signatures.isEmpty) {
      return false;
    }

    final nowSeconds =
        (now ?? DateTime.now().toUtc()).toUtc().millisecondsSinceEpoch ~/ 1000;
    final ageSeconds = (nowSeconds - timestamp).abs();
    if (ageSeconds > tolerance.inSeconds) {
      return false;
    }

    final expectedBytes = utf8.encode(
      _computeTimestampedHex(payload, secret: secret, timestamp: timestamp),
    );
    var matched = false;
    for (final candidate in signatures) {
      final candidateBytes = utf8.encode(candidate);
      if (constantTimeEquals(expectedBytes, candidateBytes)) {
        matched = true;
      }
    }
    return matched;
  }

  /// Verifies a raw payload HMAC-SHA256 hex digest (for example GitHub's
  /// `X-Hub-Signature-256: sha256=<hex>`).
  static bool verifyRaw(
    List<int> payload, {
    required String headerValue,
    required String secret,
    String prefix = 'sha256=',
  }) {
    if (secret.isEmpty) {
      return false;
    }
    var candidate = headerValue.trim();
    if (prefix.isNotEmpty) {
      if (!candidate.toLowerCase().startsWith(prefix.toLowerCase())) {
        return false;
      }
      candidate = candidate.substring(prefix.length).trim();
    }
    if (candidate.isEmpty) {
      return false;
    }

    final expected = bytesToHex(
      hmacSha256Bytes(
        Uint8List.fromList(utf8.encode(secret)),
        Uint8List.fromList(payload),
      ),
    );
    return constantTimeEquals(
      utf8.encode(expected),
      utf8.encode(candidate.toLowerCase()),
    );
  }

  static String _computeTimestampedHex(
    List<int> payload, {
    required String secret,
    required int timestamp,
  }) {
    final prefixBytes = utf8.encode('$timestamp.');
    final message = Uint8List(prefixBytes.length + payload.length);
    message.setRange(0, prefixBytes.length, prefixBytes);
    message.setRange(prefixBytes.length, message.length, payload);
    return bytesToHex(
      hmacSha256Bytes(
        Uint8List.fromList(utf8.encode(secret)),
        message,
      ),
    );
  }
}
