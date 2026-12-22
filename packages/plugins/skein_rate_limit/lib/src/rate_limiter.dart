import 'dart:io';

import 'package:skein/skein.dart';

import 'store.dart';

/// Extracts a rate-limit bucket key for [request].
typedef RateLimitKeyExtractor = String Function(SkeinRequest request);

const _maxKeyLength = 256;

/// Extracts a client identifier key from [request].
///
/// Proxy headers (`X-Forwarded-For`, `X-Real-IP`) are **ignored** unless
/// [trustProxyHeaders] is explicitly set to `true` (only enable behind a
/// trusted reverse proxy that overwrites those headers).
String defaultClientKeyExtractor(
  SkeinRequest request, {
  bool trustProxyHeaders = false,
}) {
  if (trustProxyHeaders) {
    final forwardedFor = request.headers.value('x-forwarded-for');
    if (forwardedFor != null && forwardedFor.isNotEmpty) {
      final first = forwardedFor.split(',').first.trim();
      if (first.isNotEmpty) {
        return _truncateKey(first);
      }
    }

    final realIp = request.headers.value('x-real-ip')?.trim();
    if (realIp != null && realIp.isNotEmpty) {
      return _truncateKey(realIp);
    }
  }

  final remote = request.raw.connectionInfo?.remoteAddress.address;
  return _truncateKey(remote ?? 'unknown');
}

String _truncateKey(String value) {
  if (value.length <= _maxKeyLength) return value;
  return value.substring(0, _maxKeyLength);
}

/// Composable, instance-scoped rate limiter exposing a Skein [Middleware].
final class RateLimiter {
  /// Creates a [RateLimiter].
  ///
  /// Defaults to an isolated [InMemoryRateLimitStore] and
  /// `trustProxyHeaders: false` to prevent client IP spoofing.
  RateLimiter({
    required this.limit,
    required this.window,
    RateLimitStore? store,
    this.trustProxyHeaders = false,
    this.keyPrefix = '',
    RateLimitKeyExtractor? keyExtractor,
  })  : store = store ?? InMemoryRateLimitStore(),
        _keyExtractor = keyExtractor {
    if (limit < 1) {
      throw ArgumentError.value(limit, 'limit', 'Must be at least 1.');
    }
    if (window <= Duration.zero) {
      throw ArgumentError.value(window, 'window', 'Must be greater than zero.');
    }
  }

  /// Maximum requests allowed per [window] per key.
  final int limit;

  /// Fixed-window duration.
  final Duration window;

  /// Backing state store (defaults to bounded [InMemoryRateLimitStore]).
  final RateLimitStore store;

  /// Whether to trust `X-Forwarded-For` / `X-Real-IP` when extracting keys.
  /// Defaults to `false`.
  final bool trustProxyHeaders;

  /// Optional namespace prefix prepended to each bucket key.
  final String keyPrefix;

  final RateLimitKeyExtractor? _keyExtractor;

  /// Returns a Skein [Middleware] that enforces this rate limit.
  Middleware get middleware {
    return (Handler next) {
      return (SkeinRequest request) async {
        final rawKey = _keyExtractor != null
            ? _truncateKey(_keyExtractor(request))
            : defaultClientKeyExtractor(
                request,
                trustProxyHeaders: trustProxyHeaders,
              );
        final key = keyPrefix.isEmpty ? rawKey : '$keyPrefix:$rawKey';

        final decision = await store.check(
          key: key,
          limit: limit,
          window: window,
        );

        final resetEpochSeconds =
            (decision.resetAt.millisecondsSinceEpoch / 1000).ceil();
        final rateHeaders = <String, String>{
          'x-ratelimit-limit': '${decision.limit}',
          'x-ratelimit-remaining': '${decision.remaining}',
          'x-ratelimit-reset': '$resetEpochSeconds',
        };

        if (!decision.allowed) {
          final rawSeconds = (decision.retryAfter.inMilliseconds / 1000).ceil();
          final retryAfterSeconds = rawSeconds < 1 ? 1 : rawSeconds;
          return SkeinResponse.problem(
            ProblemDetails(
              title: 'Too Many Requests',
              status: HttpStatus.tooManyRequests,
              detail: 'Rate limit exceeded. Please retry later.',
              instance: request.path,
            ),
            headers: {
              ...rateHeaders,
              HttpHeaders.retryAfterHeader: '$retryAfterSeconds',
            },
          );
        }

        final response = await next(request);
        return response.withHeaders(rateHeaders);
      };
    };
  }

  /// Releases resources held by [store].
  Future<void> close() async {
    await store.close();
  }
}

/// Optional thin [SkeinModule] that registers a [RateLimiter] in [Container]
/// and closes its backing store during graceful shutdown.
final class RateLimitPlugin extends SkeinModule {
  /// Creates a [RateLimitPlugin] owning [limiter].
  RateLimitPlugin(this.limiter);

  /// The configured [RateLimiter] instance.
  final RateLimiter limiter;

  @override
  String get name => 'rate_limit';

  @override
  void register(Container container) {
    container.registerSingleton<RateLimiter>(limiter);
  }

  @override
  Future<void> dispose() => limiter.close();
}
