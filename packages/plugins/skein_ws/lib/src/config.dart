import 'package:skein/skein.dart';

/// Resolver returning the client IP string used for per-IP connection limits.
typedef WebSocketClientIpResolver = String Function(SkeinRequest request);

/// Security and resource bounds configuration for [WebSocketManager].
class WebSocketConfig {
  /// Creates a [WebSocketConfig] with conservative production defaults.
  WebSocketConfig({
    this.maxConnections = 1024,
    this.maxConnectionsPerIp = 64,
    this.maxMessageBytes = 64 * 1024,
    this.pingInterval = const Duration(seconds: 30),
    this.idleTimeout = const Duration(minutes: 2),
    this.shutdownTimeout = const Duration(seconds: 5),
    Set<String>? allowedOrigins,
    this.clientIpResolver,
  }) : allowedOrigins = allowedOrigins == null
            ? null
            : Set.unmodifiable(
                allowedOrigins.map((o) => o.trim().toLowerCase()),
              ) {
    if (maxConnections <= 0) {
      throw ArgumentError.value(
        maxConnections,
        'maxConnections',
        'Must be greater than 0.',
      );
    }
    if (maxConnectionsPerIp <= 0) {
      throw ArgumentError.value(
        maxConnectionsPerIp,
        'maxConnectionsPerIp',
        'Must be greater than 0.',
      );
    }
    if (maxMessageBytes <= 0) {
      throw ArgumentError.value(
        maxMessageBytes,
        'maxMessageBytes',
        'Must be greater than 0.',
      );
    }
    if (pingInterval != null && pingInterval! <= Duration.zero) {
      throw ArgumentError.value(
        pingInterval,
        'pingInterval',
        'Must be null or positive.',
      );
    }
    if (idleTimeout != null && idleTimeout! <= Duration.zero) {
      throw ArgumentError.value(
        idleTimeout,
        'idleTimeout',
        'Must be null or positive.',
      );
    }
    if (shutdownTimeout < Duration.zero) {
      throw ArgumentError.value(
        shutdownTimeout,
        'shutdownTimeout',
        'Must not be negative.',
      );
    }
  }

  /// Maximum concurrent open WebSocket connections on this instance.
  final int maxConnections;

  /// Maximum concurrent open WebSocket connections allowed from one client IP.
  final int maxConnectionsPerIp;

  /// Maximum allowed incoming frame payload size in bytes.
  ///
  /// Connections sending a larger message are closed with status `1009`
  /// (`messageTooBig`).
  final int maxMessageBytes;

  /// Periodic WebSocket ping interval used by `dart:io` [WebSocket].
  final Duration? pingInterval;

  /// Maximum time a connection may remain idle (no incoming messages) before
  /// being closed with status `1001` (`goingAway`).
  final Duration? idleTimeout;

  /// Maximum time [WebSocketManager.closeAll] waits for graceful close frames.
  final Duration shutdownTimeout;

  /// Optional allowlist of exact `Origin` header values (case-insensitive) for
  /// Cross-Site WebSocket Hijacking (CSWSH) protection.
  ///
  /// When non-null, upgrade requests without a matching `Origin` header are
  /// rejected with `403 Forbidden`.
  final Set<String>? allowedOrigins;

  /// Optional custom client IP resolver (for example reading a trusted proxy
  /// header). Defaults to `request.raw.connectionInfo?.remoteAddress.address`.
  final WebSocketClientIpResolver? clientIpResolver;
}
