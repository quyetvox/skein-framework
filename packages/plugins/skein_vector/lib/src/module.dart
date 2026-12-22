import 'package:skein/skein.dart';

import 'store.dart';

/// Skein module that registers a [VectorStore] singleton and closes it on
/// shutdown.
class SkeinVectorModule extends SkeinModule {
  /// Creates a [SkeinVectorModule].
  SkeinVectorModule({required VectorStore store}) : _store = store;

  final VectorStore _store;
  bool _disposed = false;

  @override
  String get name => 'skein_vector';

  @override
  void register(Container container) {
    container.registerSingleton<VectorStore>(_store);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _store.close();
  }
}
