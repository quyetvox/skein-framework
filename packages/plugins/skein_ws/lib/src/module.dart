import 'package:skein/skein.dart';

import 'config.dart';
import 'manager.dart';

/// [SkeinModule] that registers a per-application [WebSocketManager] and
/// gracefully closes active connections on `SkeinApp.close()`.
class WebSocketModule extends SkeinModule {
  /// Creates a [WebSocketModule] with optional [config].
  WebSocketModule({WebSocketConfig? config})
      : config = config ?? WebSocketConfig(),
        manager = WebSocketManager(config: config);

  /// Module configuration.
  final WebSocketConfig config;

  /// Per-application WebSocket manager owned by this module.
  final WebSocketManager manager;

  @override
  String get name => 'skein_ws';

  /// Convenience shortcut for [WebSocketManager.upgrade].
  Handler upgrade(WebSocketHandler onConnect) => manager.upgrade(onConnect);

  @override
  void register(Container container) {
    container.registerSingleton<WebSocketManager>(manager);
  }

  @override
  Future<void> dispose() => manager.closeAll();
}
