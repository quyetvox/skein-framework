import 'dart:collection';
import 'dart:typed_data';

/// Cached HTTP response saved for an idempotency key.
class IdempotencyResponse {
  /// Creates an [IdempotencyResponse].
  IdempotencyResponse({
    required this.statusCode,
    required this.bodyBytes,
    Map<String, String> headers = const {},
  }) : headers = Map.unmodifiable(headers);

  /// HTTP status code.
  final int statusCode;

  /// Response body bytes.
  final Uint8List bodyBytes;

  /// Captured response headers (typically `content-type`).
  final Map<String, String> headers;
}

/// Result of attempting to reserve an idempotency key.
sealed class IdempotencyReservation {
  const IdempotencyReservation();
}

/// Key was reserved successfully; caller owns execution and must call
/// [IdempotencyStore.complete] or [IdempotencyStore.release].
final class IdempotencyAcquired extends IdempotencyReservation {
  /// Creates an [IdempotencyAcquired].
  const IdempotencyAcquired();
}

/// A prior completed response exists for this key and request fingerprint.
final class IdempotencyReplay extends IdempotencyReservation {
  /// Creates an [IdempotencyReplay].
  const IdempotencyReplay(this.response);

  /// Previously stored response.
  final IdempotencyResponse response;
}

/// Another request with the same key is currently in flight.
final class IdempotencyInFlight extends IdempotencyReservation {
  /// Creates an [IdempotencyInFlight].
  const IdempotencyInFlight();
}

/// Key was already used with a different request fingerprint.
final class IdempotencyConflict extends IdempotencyReservation {
  /// Creates an [IdempotencyConflict].
  const IdempotencyConflict();
}

/// Port interface implemented by a concrete idempotency store (Redis, SQL) or
/// [InMemoryIdempotencyStore].
abstract interface class IdempotencyStore {
  /// Atomically reserves [key] bound to [fingerprint].
  Future<IdempotencyReservation> reserve(
    String key,
    String fingerprint, {
    required Duration ttl,
  });

  /// Marks [key] as completed with [response].
  Future<void> complete(
    String key,
    IdempotencyResponse response, {
    required Duration ttl,
  });

  /// Releases an in-flight reservation after an unexpected error so the client
  /// can retry safely.
  Future<void> release(String key);

  /// Releases underlying resources.
  Future<void> close();
}

class _Record {
  _Record({
    required this.fingerprint,
    required this.expiresAt,
  });

  final String fingerprint;
  DateTime expiresAt;
  IdempotencyResponse? response;

  bool isExpiredAt(DateTime now) => !now.isBefore(expiresAt);
}

/// Bounded in-memory [IdempotencyStore] for local development and unit tests.
class InMemoryIdempotencyStore implements IdempotencyStore {
  /// Creates an [InMemoryIdempotencyStore].
  InMemoryIdempotencyStore({
    this.maxEntries = 10000,
    DateTime Function()? clock,
  }) : _clock = clock ?? _defaultClock {
    if (maxEntries < 1) {
      throw ArgumentError.value(maxEntries, 'maxEntries', 'Must be >= 1.');
    }
  }

  static DateTime _defaultClock() => DateTime.now().toUtc();

  /// Hard upper bound on stored records.
  final int maxEntries;

  final DateTime Function() _clock;
  final LinkedHashMap<String, _Record> _records =
      LinkedHashMap<String, _Record>();
  bool _closed = false;

  @override
  Future<IdempotencyReservation> reserve(
    String key,
    String fingerprint, {
    required Duration ttl,
  }) async {
    _ensureOpen();
    final now = _clock();
    final existing = _records[key];
    if (existing != null && !existing.isExpiredAt(now)) {
      if (existing.fingerprint != fingerprint) {
        return const IdempotencyConflict();
      }
      final resp = existing.response;
      if (resp != null) {
        return IdempotencyReplay(resp);
      }
      return const IdempotencyInFlight();
    }

    _records.remove(key);
    _records[key] = _Record(
      fingerprint: fingerprint,
      expiresAt: now.add(ttl),
    );
    _evictIfNeeded(now);
    return const IdempotencyAcquired();
  }

  @override
  Future<void> complete(
    String key,
    IdempotencyResponse response, {
    required Duration ttl,
  }) async {
    _ensureOpen();
    final existing = _records[key];
    if (existing == null) return;
    existing.response = response;
    existing.expiresAt = _clock().add(ttl);
  }

  @override
  Future<void> release(String key) async {
    if (_closed) return;
    final existing = _records[key];
    if (existing != null && existing.response == null) {
      _records.remove(key);
    }
  }

  @override
  Future<void> close() async {
    _closed = true;
    _records.clear();
  }

  void _evictIfNeeded(DateTime now) {
    if (_records.length <= maxEntries) return;
    _records.removeWhere((_, r) => r.isExpiredAt(now));
    while (_records.length > maxEntries) {
      _records.remove(_records.keys.first);
    }
  }

  void _ensureOpen() {
    if (_closed) {
      throw StateError('InMemoryIdempotencyStore is closed.');
    }
  }
}
