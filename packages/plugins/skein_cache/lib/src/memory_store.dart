import 'dart:collection';

import 'store.dart';

class _CacheEntry {
  _CacheEntry(this.value, this.expiresAt);

  final Object? value;
  final DateTime? expiresAt;

  bool isExpiredAt(DateTime now) =>
      expiresAt != null && !now.isBefore(expiresAt!);
}

/// Bounded in-memory LRU/TTL [CacheStore] with singleflight `getOrSet`
/// coalescing for local development and unit tests.
class InMemoryCacheStore implements CacheStore {
  /// Creates an [InMemoryCacheStore].
  InMemoryCacheStore({
    this.maxEntries = 10000,
    this.defaultTtl = const Duration(minutes: 5),
    DateTime Function()? clock,
  }) : _clock = clock ?? _defaultClock {
    if (maxEntries < 1) {
      throw ArgumentError.value(maxEntries, 'maxEntries', 'Must be >= 1.');
    }
    if (defaultTtl != null && defaultTtl! <= Duration.zero) {
      throw ArgumentError.value(defaultTtl, 'defaultTtl', 'Must be positive.');
    }
  }

  static DateTime _defaultClock() => DateTime.now().toUtc();

  /// Hard upper bound on live cached entries (evicts least-recently-used).
  final int maxEntries;

  /// Default TTL applied when [set] / [getOrSet] omits `ttl`.
  final Duration? defaultTtl;

  final DateTime Function() _clock;
  final LinkedHashMap<String, _CacheEntry> _entries =
      LinkedHashMap<String, _CacheEntry>();
  final Map<String, Future<Object?>> _inFlight = {};
  bool _closed = false;

  /// Number of currently stored (possibly un-swept) entries.
  int get length => _entries.length;

  @override
  Future<Object?> get(String key) async {
    _ensureOpen();
    _validateKey(key);
    final entry = _entries[key];
    if (entry == null) return null;
    if (entry.isExpiredAt(_clock())) {
      _entries.remove(key);
      return null;
    }
    // Promote to most-recently-used position.
    _entries.remove(key);
    _entries[key] = entry;
    return entry.value;
  }

  @override
  Future<void> set(String key, Object? value, {Duration? ttl}) async {
    _ensureOpen();
    _validateKey(key);
    final effectiveTtl = ttl ?? defaultTtl;
    if (effectiveTtl != null && effectiveTtl <= Duration.zero) {
      throw ArgumentError.value(effectiveTtl, 'ttl', 'Must be positive.');
    }
    final now = _clock();
    final expiresAt = effectiveTtl == null ? null : now.add(effectiveTtl);

    _entries.remove(key);
    _entries[key] = _CacheEntry(value, expiresAt);
    _evictIfNeeded(now);
  }

  @override
  Future<T> getOrSet<T>(
    String key,
    Future<T> Function() loader, {
    Duration? ttl,
  }) async {
    _ensureOpen();
    _validateKey(key);

    final cached = await get(key);
    if (cached != null) return cached as T;

    final existing = _inFlight[key];
    if (existing != null) {
      return await existing as T;
    }

    final future = () async {
      final value = await loader();
      if (!_closed) {
        await set(key, value, ttl: ttl);
      }
      return value as Object?;
    }();

    _inFlight[key] = future;
    try {
      return await future as T;
    } finally {
      _inFlight.remove(key);
    }
  }

  @override
  Future<bool> delete(String key) async {
    _ensureOpen();
    _validateKey(key);
    final entry = _entries.remove(key);
    if (entry == null) return false;
    return !entry.isExpiredAt(_clock());
  }

  @override
  Future<void> clear() async {
    _ensureOpen();
    _entries.clear();
  }

  @override
  Future<void> close() async {
    _closed = true;
    _entries.clear();
    _inFlight.clear();
  }

  void _evictIfNeeded(DateTime now) {
    if (_entries.length <= maxEntries) return;
    // First remove expired entries before evicting live LRU entries.
    _entries.removeWhere((_, entry) => entry.isExpiredAt(now));
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  void _ensureOpen() {
    if (_closed) {
      throw StateError('InMemoryCacheStore is closed.');
    }
  }

  void _validateKey(String key) {
    if (key.isEmpty || key.contains('\u0000')) {
      throw ArgumentError.value(key, 'key', 'Invalid cache key.');
    }
  }
}
