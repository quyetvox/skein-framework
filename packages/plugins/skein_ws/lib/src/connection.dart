import 'dart:async';
import 'dart:io';

import 'package:skein/skein.dart';

/// Callback invoked for each incoming WebSocket message (either [String] or
/// `List<int>`).
typedef WebSocketMessageCallback = FutureOr<void> Function(Object message);

/// Callback invoked once when the WebSocket connection closes.
typedef WebSocketCloseCallback = FutureOr<void> Function(
  int? closeCode,
  String? closeReason,
);

/// Managed wrapper around a `dart:io` [WebSocket] connection.
class WebSocketConnection {
  /// Creates a [WebSocketConnection].
  WebSocketConnection({
    required this.id,
    required this.clientIp,
    required this.request,
    required WebSocket socket,
  }) : _socket = socket;

  /// Unique connection identifier scoped to its owning [WebSocketManager].
  final String id;

  /// Client IP resolved during the upgrade handshake.
  final String clientIp;

  /// The HTTP upgrade request that opened this connection.
  final SkeinRequest request;

  final WebSocket _socket;
  final Completer<void> _done = Completer<void>();

  WebSocketMessageCallback? _onMessage;
  WebSocketCloseCallback? _onClose;
  bool _closed = false;

  /// Whether this connection has been closed.
  bool get isClosed => _closed || _socket.readyState == WebSocket.closed;

  /// The close status code received from the peer or sent locally, if closed.
  int? get closeCode => _socket.closeCode;

  /// The close reason string received from the peer or sent locally, if closed.
  String? get closeReason => _socket.closeReason;

  /// Completes when the underlying socket finishes closing.
  Future<void> get done => _done.future;

  /// Registers the handler for incoming messages (`String` or `List<int>`).
  void onMessage(WebSocketMessageCallback callback) {
    _onMessage = callback;
  }

  /// Registers a callback invoked when the connection closes.
  void onClose(WebSocketCloseCallback callback) {
    _onClose = callback;
  }

  /// Sends a UTF-8 text frame to the peer.
  void sendText(String text) {
    if (!isClosed) {
      _socket.add(text);
    }
  }

  /// Sends a binary frame to the peer.
  void sendBytes(List<int> bytes) {
    if (!isClosed) {
      _socket.add(bytes);
    }
  }

  /// Gracefully closes the WebSocket with optional [code] and [reason].
  Future<void> close([
    int code = WebSocketStatus.normalClosure,
    String? reason,
  ]) async {
    if (_closed) {
      return;
    }
    _closed = true;
    await _socket.close(code, reason);
  }

  /// Internal message dispatcher invoked by [WebSocketManager].
  FutureOr<void> dispatchMessage(Object message) => _onMessage?.call(message);

  /// Internal completion hook invoked by [WebSocketManager].
  Future<void> markClosed() async {
    _closed = true;
    try {
      await _onClose?.call(_socket.closeCode, _socket.closeReason);
    } finally {
      if (!_done.isCompleted) {
        _done.complete();
      }
    }
  }
}
