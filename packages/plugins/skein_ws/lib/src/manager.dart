import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:skein/skein.dart';

import 'config.dart';
import 'connection.dart';

/// Handler invoked after a WebSocket upgrade succeeds.
typedef WebSocketHandler = FutureOr<void> Function(
  WebSocketConnection connection,
);

/// Per-application WebSocket connection manager with CSWSH Origin checking,
/// connection/IP limits, message size enforcement, idle timeouts, and graceful
/// shutdown.
///
/// Every [SkeinApp] owns its own [WebSocketManager]; no process-global state
/// is shared.
class WebSocketManager {
  /// Creates a [WebSocketManager] configured by [config].
  WebSocketManager({WebSocketConfig? config})
      : config = config ?? WebSocketConfig();

  /// Active security and resource bounds configuration.
  final WebSocketConfig config;

  final Set<WebSocketConnection> _connections = <WebSocketConnection>{};
  final Map<String, int> _connectionsByIp = <String, int>{};

  int _sequence = 0;
  bool _shuttingDown = false;

  /// Number of currently active WebSocket connections.
  int get activeConnections => _connections.length;

  /// Number of currently active WebSocket connections for [ip].
  int activeConnectionsForIp(String ip) => _connectionsByIp[ip] ?? 0;

  /// Returns a Skein [Handler] that validates and upgrades incoming requests
  /// to WebSocket connections, invoking [onConnect] for each accepted socket.
  Handler upgrade(WebSocketHandler onConnect) {
    return (req) async {
      if (!WebSocketTransformer.isUpgradeRequest(req.raw)) {
        throw const BadRequestException(
            'Expected a WebSocket upgrade request.');
      }

      if (!_isOriginAllowed(req)) {
        throw const ForbiddenException('WebSocket Origin is not allowed.');
      }

      if (_shuttingDown) {
        throw const ServiceUnavailableException('Server is shutting down.');
      }

      if (_connections.length >= config.maxConnections) {
        throw const ServiceUnavailableException(
          'Maximum WebSocket connections reached.',
        );
      }

      final clientIp = _resolveClientIp(req);
      final ipCount = _connectionsByIp[clientIp] ?? 0;
      if (ipCount >= config.maxConnectionsPerIp) {
        return SkeinResponse.problem(
          ProblemDetails(
            type: 'https://skein.dev/problems/too-many-requests',
            title: 'Too Many Requests',
            status: HttpStatus.tooManyRequests,
            detail: 'Maximum WebSocket connections per IP reached.',
            instance: req.path,
          ),
        );
      }

      // Reserve the slot before awaiting upgrade to avoid TOCTOU over-admission.
      _connectionsByIp[clientIp] = ipCount + 1;
      WebSocket socket;
      try {
        socket = await WebSocketTransformer.upgrade(req.raw);
      } catch (_) {
        _decrementIp(clientIp);
        rethrow;
      }

      socket.pingInterval = config.pingInterval;
      _sequence++;
      final connection = WebSocketConnection(
        id: 'ws-$_sequence',
        clientIp: clientIp,
        request: req,
        socket: socket,
      );
      _connections.add(connection);

      try {
        await onConnect(connection);
      } catch (error) {
        req.context.logger.error(
          'WebSocket onConnect handler failed.',
          fields: {'wsId': connection.id, 'path': req.path},
          error: error,
        );
        await _teardown(
          connection,
          socket,
          WebSocketStatus.internalServerError,
          'Connection setup failed.',
        );
        return SkeinResponse.upgraded();
      }

      _listen(connection, socket);
      return SkeinResponse.upgraded();
    };
  }

  /// Stops accepting new upgrades and closes all active connections with code
  /// `1001` (`goingAway`), bounded by [timeout] (or [WebSocketConfig.shutdownTimeout]).
  Future<void> closeAll({Duration? timeout}) async {
    _shuttingDown = true;
    final snapshot = List<WebSocketConnection>.of(_connections);
    if (snapshot.isEmpty) {
      return;
    }

    final effectiveTimeout = timeout ?? config.shutdownTimeout;
    final futures = snapshot.map(
      (c) => c.close(WebSocketStatus.goingAway, 'Server shutting down.'),
    );
    try {
      await Future.wait(futures).timeout(effectiveTimeout);
    } on TimeoutException {
      // Connections still open after timeout will be closed by server shutdown.
    }
  }

  void _listen(WebSocketConnection connection, WebSocket socket) {
    Timer? idleTimer;

    void resetIdleTimer() {
      final timeout = config.idleTimeout;
      if (timeout == null) {
        return;
      }
      idleTimer?.cancel();
      idleTimer = Timer(timeout, () {
        unawaited(
          connection.close(WebSocketStatus.goingAway, 'Idle timeout.'),
        );
      });
    }

    resetIdleTimer();

    socket.listen(
      (dynamic data) {
        resetIdleTimer();
        final size = _payloadSizeBytes(data);
        if (size > config.maxMessageBytes) {
          unawaited(
            connection.close(
              WebSocketStatus.messageTooBig,
              'Message exceeds maxMessageBytes.',
            ),
          );
          return;
        }
        if (data is Object) {
          unawaited(
            Future<void>.sync(() => connection.dispatchMessage(data))
                .catchError(
              (Object error) {
                connection.request.context.logger.error(
                  'WebSocket message handler failed.',
                  fields: {'wsId': connection.id},
                  error: error,
                );
              },
            ),
          );
        }
      },
      onError: (Object error) {
        connection.request.context.logger.warning(
          'WebSocket stream error.',
          fields: {'wsId': connection.id},
          error: error,
        );
      },
      onDone: () {
        idleTimer?.cancel();
        _connections.remove(connection);
        _decrementIp(connection.clientIp);
        unawaited(connection.markClosed());
      },
      cancelOnError: true,
    );
  }

  Future<void> _teardown(
    WebSocketConnection connection,
    WebSocket socket,
    int closeCode,
    String reason,
  ) async {
    _connections.remove(connection);
    _decrementIp(connection.clientIp);
    try {
      await connection.close(closeCode, reason);
    } finally {
      await connection.markClosed();
    }
  }

  bool _isOriginAllowed(SkeinRequest req) {
    final allowed = config.allowedOrigins;
    if (allowed == null) {
      return true;
    }
    final origin = req.headers.value('origin')?.trim().toLowerCase();
    if (origin == null || origin.isEmpty) {
      return false;
    }
    return allowed.contains(origin);
  }

  String _resolveClientIp(SkeinRequest req) {
    final custom = config.clientIpResolver;
    if (custom != null) {
      return custom(req);
    }
    return req.raw.connectionInfo?.remoteAddress.address ?? 'unknown';
  }

  void _decrementIp(String ip) {
    final current = _connectionsByIp[ip];
    if (current == null || current <= 1) {
      _connectionsByIp.remove(ip);
    } else {
      _connectionsByIp[ip] = current - 1;
    }
  }

  static int _payloadSizeBytes(dynamic data) {
    if (data is List<int>) {
      return data.length;
    }
    if (data is String) {
      return utf8.encode(data).length;
    }
    return 0;
  }
}
