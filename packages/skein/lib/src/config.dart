/// Configuration options for a [SkeinApp] instance.
///
/// Defaults are intentionally conservative to reduce denial-of-service and
/// common web vulnerability risks out of the box.
class SkeinConfig {
  /// Creates a [SkeinConfig] with secure defaults.
  const SkeinConfig({
    this.maxBodyBytes = 1024 * 1024,
    this.requestTimeout = const Duration(seconds: 30),
    this.securityHeaders = defaultSecurityHeaders,
  });

  /// Baseline HTTP security headers added to every response by default.
  static const Map<String, String> defaultSecurityHeaders = {
    'x-content-type-options': 'nosniff',
    'x-frame-options': 'DENY',
    'referrer-policy': 'no-referrer',
  };

  /// Maximum allowed request body size in bytes (defaults to 1 MiB).
  final int maxBodyBytes;

  /// Maximum duration allowed for handling a single request.
  final Duration requestTimeout;

  /// Security headers applied to every response unless already set.
  final Map<String, String> securityHeaders;
}
