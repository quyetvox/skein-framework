import 'package:skein/skein.dart';

import 'store.dart';

/// Skein module that registers an [IdempotencyStore] singleton and closes it
/// on shutdown.
class SkeinIdempotencyModule extends SkeinModule {
  /// Creates a [SkeinIdempotencyModule].
  SkeinIdempotencyModule({IdempotencyStore? store})
      : _store = store ?? InMemoryIdempotencyStore();

  final IdempotencyStore _store;
  bool _disposed = false;

  /// Backing store instance.
  IdempotencyStore get store => _store;

  @override
  String get name => 'skein_idempotency';

  @override
  void register(Container container) {
    container.registerSingleton<IdempotencyStore>(_store);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _store.close();
  }
}
