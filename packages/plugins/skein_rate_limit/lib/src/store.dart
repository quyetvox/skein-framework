import 'dart:async';

/// Returns the current timestamp. Injectable for deterministic testing.
typedef Clock = DateTime Function();

DateTime _utcNow() => DateTime.now().toUtc();

/// Outcome of a single rate-limit evaluation.
final class RateLimitDecision {
  /// Creates a [RateLimitDecision].
  const RateLimitDecision({
    required this.allowed,
    required this.limit,
    required this.remaining,
    required this.resetAt,
    required this.retryAfter,
  });

  /// Whether the request is allowed to proceed.
  final bool allowed;

  /// Maximum requests allowed per window.
  final int limit;

  /// Remaining requests allowed in the current window (`0..limit`).
  final int remaining;

  /// UTC timestamp when the current window resets.
  final DateTime resetAt;

  /// How long the caller should wait before retrying (`Duration.zero` when allowed).
  final Duration retryAfter;
}

/// Small port for rate-limit state storage.
///
/// Host applications can implement this interface against Redis or another
/// shared store without coupling `skein_rate_limit` to any cache plugin.
abstract interface class RateLimitStore {
  /// Checks and records one hit for [key] under [limit] per [window].
  FutureOr<RateLimitDecision> check({
    required String key,
    required int limit,
    required Duration window,
  });

  /// Releases resources held by this store.
  FutureOr<void> close();
}

final class _FixedWindowBucket {
  _FixedWindowBucket({
    required this.count,
    required this.resetAt,
  });

  int count;
  DateTime resetAt;
}

/// Bounded, instance-scoped, fixed-window in-memory [RateLimitStore].
///
/// Runs in `O(1)` average time per check and caps memory at [maxKeys].
/// Not shared across processes or replicas.
final class InMemoryRateLimitStore implements RateLimitStore {
  /// Creates an [InMemoryRateLimitStore].
  InMemoryRateLimitStore({
    this.maxKeys = 50000,
    Clock? clock,
  }) : _clock = clock ?? _utcNow {
    if (maxKeys < 1) {
      throw ArgumentError.value(maxKeys, 'maxKeys', 'Must be at least 1.');
    }
  }

  /// Maximum number of distinct keys retained in memory.
  final int maxKeys;

  final Clock _clock;
  final Map<String, _FixedWindowBucket> _buckets = {};

  /// Current number of tracked keys (exposed for diagnostics and tests).
  int get length => _buckets.length;

  @override
  RateLimitDecision check({
    required String key,
    required int limit,
    required Duration window,
  }) {
    final now = _clock().toUtc();
    final existing = _buckets[key];

    if (existing == null || !now.isBefore(existing.resetAt)) {
      if (existing == null && _buckets.length >= maxKeys) {
        _evictExpired(now);
        if (_buckets.length >= maxKeys) {
          _buckets.remove(_buckets.keys.first);
        }
      }

      final resetAt = now.add(window);
      final bucket = _FixedWindowBucket(count: 1, resetAt: resetAt);
      _buckets[key] = bucket;
      return RateLimitDecision(
        allowed: true,
        limit: limit,
        remaining: limit > 1 ? limit - 1 : 0,
        resetAt: resetAt,
        retryAfter: Duration.zero,
      );
    }

    if (existing.count >= limit) {
      final rawWait = existing.resetAt.difference(now);
      return RateLimitDecision(
        allowed: false,
        limit: limit,
        remaining: 0,
        resetAt: existing.resetAt,
        retryAfter: rawWait.isNegative ? Duration.zero : rawWait,
      );
    }

    existing.count += 1;
    final remaining = limit - existing.count;
    return RateLimitDecision(
      allowed: true,
      limit: limit,
      remaining: remaining > 0 ? remaining : 0,
      resetAt: existing.resetAt,
      retryAfter: Duration.zero,
    );
  }

  void _evictExpired(DateTime now) {
    _buckets.removeWhere((_, bucket) => !now.isBefore(bucket.resetAt));
  }

  @override
  void close() {
    _buckets.clear();
  }
}
