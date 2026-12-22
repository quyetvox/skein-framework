/// Port interface implemented by a concrete cache backend (Redis, Valkey,
/// Memcached) or [InMemoryCacheStore].
abstract interface class CacheStore {
  /// Returns the cached value for [key], or `null` if missing or expired.
  Future<Object?> get(String key);

  /// Stores [value] under [key] with an optional [ttl].
  Future<void> set(String key, Object? value, {Duration? ttl});

  /// Returns the cached value for [key], or computes it via [loader], caches
  /// it for [ttl], and returns it. Concurrent misses for the same [key] are
  /// coalesced where supported to prevent cache stampedes.
  Future<T> getOrSet<T>(
    String key,
    Future<T> Function() loader, {
    Duration? ttl,
  });

  /// Removes [key] from the cache, returning `true` if a live entry existed.
  Future<bool> delete(String key);

  /// Clears all entries in this cache instance.
  Future<void> clear();

  /// Releases underlying resources.
  Future<void> close();
}
