import 'dart:io';

import 'http.dart';

/// Explicit Cross-Origin Resource Sharing (CORS) configuration.
///
/// CORS is disabled by default in Skein. Enable it only with explicit origins
/// and methods appropriate for your application.
class CorsConfig {
  /// Creates a [CorsConfig].
  ///
  /// Throws an [ArgumentError] if [allowCredentials] is `true` while
  /// [allowedOrigins] contains wildcard `'*'`, preventing an insecure
  /// credential-reflection misconfiguration.
  CorsConfig({
    required this.allowedOrigins,
    this.allowedMethods = const ['GET', 'POST', 'PUT', 'PATCH', 'DELETE'],
    this.allowedHeaders = const ['Content-Type', 'Authorization'],
    this.exposedHeaders = const [],
    this.allowCredentials = false,
    this.maxAge = const Duration(minutes: 10),
  }) {
    if (allowCredentials && allowedOrigins.contains('*')) {
      throw ArgumentError(
        'CorsConfig cannot combine allowCredentials=true with wildcard "*" origin.',
      );
    }
  }

  /// Allowed origins (exact match or `'*'` when [allowCredentials] is `false`).
  final List<String> allowedOrigins;

  /// Allowed HTTP methods for preflight responses.
  final List<String> allowedMethods;

  /// Allowed request headers for preflight responses.
  final List<String> allowedHeaders;

  /// Response headers exposed to browsers.
  final List<String> exposedHeaders;

  /// Whether `Access-Control-Allow-Credentials: true` is sent.
  final bool allowCredentials;

  /// Preflight cache duration (`Access-Control-Max-Age`).
  final Duration maxAge;

  /// Returns the value to emit for `Access-Control-Allow-Origin`, or `null` if
  /// [origin] is not permitted.
  String? resolveOrigin(String origin) {
    if (allowedOrigins.contains(origin)) {
      return origin;
    }
    if (!allowCredentials && allowedOrigins.contains('*')) {
      return '*';
    }
    return null;
  }
}

/// Creates a [Middleware] enforcing the given [CorsConfig].
Middleware corsMiddleware(CorsConfig config) {
  final methodsHeader = config.allowedMethods.join(', ');
  final headersHeader = config.allowedHeaders.join(', ');
  final exposedHeader = config.exposedHeaders.join(', ');
  final maxAgeHeader = config.maxAge.inSeconds.toString();

  return (Handler next) {
    return (SkeinRequest request) async {
      final origin = request.headers.value('origin');
      if (origin == null || origin.isEmpty) {
        return next(request);
      }

      final allowedOrigin = config.resolveOrigin(origin);
      if (allowedOrigin == null) {
        if (request.method == 'OPTIONS' &&
            request.headers.value('access-control-request-method') != null) {
          return SkeinResponse(
            statusCode: HttpStatus.forbidden,
            headers: const {'vary': 'Origin'},
          );
        }
        return next(request);
      }

      final corsHeaders = <String, String>{
        'access-control-allow-origin': allowedOrigin,
        if (allowedOrigin != '*') 'vary': 'Origin',
        if (config.allowCredentials) 'access-control-allow-credentials': 'true',
        if (exposedHeader.isNotEmpty)
          'access-control-expose-headers': exposedHeader,
      };

      if (request.method == 'OPTIONS' &&
          request.headers.value('access-control-request-method') != null) {
        return SkeinResponse.noContent(
          headers: {
            ...corsHeaders,
            'access-control-allow-methods': methodsHeader,
            if (headersHeader.isNotEmpty)
              'access-control-allow-headers': headersHeader,
            'access-control-max-age': maxAgeHeader,
          },
        );
      }

      final response = await next(request);
      return response.withHeaders(corsHeaders);
    };
  };
}
