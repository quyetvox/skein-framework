import 'package:skein/skein.dart';

import 'storage.dart';

/// Skein module that registers an [ObjectStorage] singleton and closes it on
/// shutdown.
class SkeinStorageModule extends SkeinModule {
  /// Creates a [SkeinStorageModule].
  SkeinStorageModule({required ObjectStorage storage}) : _storage = storage;

  final ObjectStorage _storage;
  bool _disposed = false;

  @override
  String get name => 'skein_storage';

  @override
  void register(Container container) {
    container.registerSingleton<ObjectStorage>(_storage);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _storage.close();
  }
}
