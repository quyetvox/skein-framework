import 'dart:typed_data';

import 'package:skein/skein.dart';

import 'store.dart';

/// Builds a Skein [Middleware] that enforces `Idempotency-Key` semantics on
/// mutating HTTP methods (`POST`, `PUT`, `PATCH`, `DELETE`).
Middleware idempotencyMiddleware({
  required IdempotencyStore store,
  String headerName = 'idempotency-key',
  Duration ttl = const Duration(hours: 24),
  int maxKeyLength = 128,
  Set<String> methods = const {'POST', 'PUT', 'PATCH', 'DELETE'},
  bool requiredHeader = false,
}) {
  final lowerHeader = headerName.toLowerCase();
  final upperMethods = methods.map((m) => m.toUpperCase()).toSet();

  return (Handler next) {
    return (SkeinRequest req) async {
      if (!upperMethods.contains(req.method.toUpperCase())) {
        return next(req);
      }

      final rawKey = req.raw.headers.value(lowerHeader)?.trim();
      if (rawKey == null || rawKey.isEmpty) {
        if (requiredHeader) {
          throw const BadRequestException(
            'Missing required Idempotency-Key header.',
          );
        }
        return next(req);
      }

      if (rawKey.length > maxKeyLength ||
          rawKey.contains('\u0000') ||
          rawKey.contains('\r') ||
          rawKey.contains('\n')) {
        throw const BadRequestException('Invalid Idempotency-Key header.');
      }

      final bodyBytes = await req.readBytes();
      final fingerprint =
          '${req.method.toUpperCase()} ${req.path} ${_fnv1a64Hex(bodyBytes)}';

      final reservation = await store.reserve(rawKey, fingerprint, ttl: ttl);
      switch (reservation) {
        case IdempotencyConflict():
          throw const ConflictException(
            'Idempotency-Key was already used with a different request payload.',
          );
        case IdempotencyInFlight():
          throw const ConflictException(
            'A request with this Idempotency-Key is already in progress.',
          );
        case IdempotencyReplay(:final response):
          return SkeinResponse(
            statusCode: response.statusCode,
            bodyBytes: response.bodyBytes,
            headers: {
              ...response.headers,
              'x-idempotency-replayed': 'true',
            },
          );
        case IdempotencyAcquired():
          try {
            final res = await next(req);
            if (!res.isUpgraded &&
                res.bodyStream == null &&
                res.statusCode < 500) {
              final capturedHeaders = <String, String>{};
              final contentType = res.headers['content-type'];
              if (contentType != null) {
                capturedHeaders['content-type'] = contentType;
              }
              await store.complete(
                rawKey,
                IdempotencyResponse(
                  statusCode: res.statusCode,
                  bodyBytes: Uint8List.fromList(res.bodyBytes),
                  headers: capturedHeaders,
                ),
                ttl: ttl,
              );
            } else {
              await store.release(rawKey);
            }
            return res;
          } catch (_) {
            await store.release(rawKey);
            rethrow;
          }
      }
    };
  };
}

/// Fast non-cryptographic 64-bit FNV-1a hex fingerprint for request bodies.
String _fnv1a64Hex(Uint8List bytes) {
  var hash = 0xcbf29ce484222325;
  const prime = 0x100000001b3;
  for (final byte in bytes) {
    hash ^= byte;
    hash = (hash * prime);
  }
  return hash.toRadixString(16).padLeft(16, '0');
}
