import 'package:skein/skein.dart';

import 'memory_store.dart';
import 'store.dart';

/// Skein module that registers a [CacheStore] singleton and closes it on
/// shutdown.
class SkeinCacheModule extends SkeinModule {
  /// Creates a [SkeinCacheModule]. Uses a bounded [InMemoryCacheStore] when
  /// [store] is omitted.
  SkeinCacheModule({CacheStore? store})
      : _store = store ?? InMemoryCacheStore();

  final CacheStore _store;
  bool _disposed = false;

  @override
  String get name => 'skein_cache';

  @override
  void register(Container container) {
    container.registerSingleton<CacheStore>(_store);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _store.close();
  }
}
