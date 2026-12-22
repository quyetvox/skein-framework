import 'dart:io';

import 'cors.dart';
import 'worker.dart';

/// Configuration options for a [SkeinApp] instance.
///
/// Defaults are intentionally conservative to reduce denial-of-service and
/// common web vulnerability risks out of the box.
class SkeinConfig {
  /// Creates a [SkeinConfig] with secure defaults.
  const SkeinConfig({
    this.maxBodyBytes = 1024 * 1024,
    this.bodyReadTimeout = const Duration(seconds: 15),
    this.requestTimeout = const Duration(seconds: 30),
    this.idleTimeout = const Duration(seconds: 120),
    this.shutdownGracePeriod = const Duration(seconds: 15),
    this.debug = false,
    this.requestIdHeader = 'x-request-id',
    this.instanceName,
    this.securityHeaders = defaultSecurityHeaders,
    this.cors,
    this.workers = 0,
    this.workerConfig,
    this.nativeDir,
  });

  /// Baseline HTTP security headers added to every response by default.
  static const Map<String, String> defaultSecurityHeaders = {
    'x-content-type-options': 'nosniff',
    'x-frame-options': 'DENY',
    'referrer-policy': 'no-referrer',
  };

  /// Maximum allowed request body size in bytes (defaults to 1 MiB).
  final int maxBodyBytes;

  /// Maximum time allowed to read a request body stream (slow-client guard).
  final Duration bodyReadTimeout;

  /// Maximum duration allowed for handling a single request.
  final Duration requestTimeout;

  /// Maximum idle keep-alive connection timeout passed to `HttpServer`.
  final Duration idleTimeout;

  /// Maximum time to wait for in-flight requests to drain during shutdown.
  final Duration shutdownGracePeriod;

  /// When `false` (default), internal exception details are masked in client
  /// error responses.
  final bool debug;

  /// Header name used to propagate or generate per-request correlation IDs.
  final String requestIdHeader;

  /// Optional name identifying this app instance in structured logs/metrics.
  final String? instanceName;

  /// Security headers applied to every response unless already set.
  final Map<String, String> securityHeaders;

  /// Optional explicit CORS configuration (`null` means CORS is closed).
  final CorsConfig? cors;

  /// Number of worker isolates managed automatically by `SkeinApp`.
  ///
  /// Defaults to `0` (inline execution, zero isolates spawned). Set to `> 0`
  /// (or [WorkerConfig.autoWorkers]) to enable the isolate pool.
  final int workers;

  /// Optional bounds, timeout, and restart settings for the Core [Worker].
  final WorkerConfig? workerConfig;

  /// Optional centralized directory containing prebuilt native plugin
  /// libraries (for example `'native'`). Falls back to `SKEIN_NATIVE_DIR` or
  /// `./native`.
  final String? nativeDir;
}

/// Thrown when startup configuration validation fails.
class ConfigValidationException implements Exception {
  /// Creates a [ConfigValidationException] containing all validation [errors].
  ConfigValidationException(List<String> errors)
      : errors = List.unmodifiable(errors);

  /// Collected configuration error messages.
  final List<String> errors;

  @override
  String toString() => 'ConfigValidationException:\n - ${errors.join('\n - ')}';
}

/// Helper for reading and validating typed configuration from environment
/// variables at application startup.
///
/// Accepts an injectable [environment] map so configuration loading can be
/// unit-tested without mutating process environment variables.
class EnvConfig {
  /// Creates an [EnvConfig] backed by [environment] (defaults to
  /// `Platform.environment`).
  EnvConfig([Map<String, String>? environment])
      : _env = environment ?? Platform.environment;

  /// Creates an [EnvConfig] that layers a local `.env` file beneath
  /// [environment] (defaults to `Platform.environment`).
  ///
  /// Missing `.env` files are ignored silently so the same startup code works
  /// in Docker, Kubernetes, Cloud Run, and AWS where variables are injected by
  /// the runtime. By default ([override] is `false`), variables already set in
  /// [environment] always take precedence.
  factory EnvConfig.fromDotEnv({
    String path = '.env',
    Map<String, String>? environment,
    bool override = false,
  }) {
    final base = Map<String, String>.of(environment ?? Platform.environment);
    final file = File(path);
    if (!file.existsSync()) {
      return EnvConfig(base);
    }

    final parsed = parseDotEnv(file.readAsStringSync());
    for (final entry in parsed.entries) {
      if (override || !base.containsKey(entry.key)) {
        base[entry.key] = entry.value;
      }
    }
    return EnvConfig(base);
  }

  /// Parses `.env`-formatted [content] into a key/value map.
  ///
  /// Supports blank lines, `#` comments, an optional `export ` prefix,
  /// single-quoted literal values, double-quoted values (`\n`, `\r`, `\t`,
  /// `\"`, `\\`), and unquoted inline `#` comments preceded by whitespace.
  static Map<String, String> parseDotEnv(String content) {
    final result = <String, String>{};
    var normalized = content;
    if (normalized.startsWith('\uFEFF')) {
      normalized = normalized.substring(1);
    }

    for (final rawLine in normalized.split(RegExp(r'\r?\n'))) {
      var line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) {
        continue;
      }
      if (line.startsWith('export ')) {
        line = line.substring(7).trimLeft();
      }
      final eqIndex = line.indexOf('=');
      if (eqIndex <= 0) {
        continue;
      }
      final key = line.substring(0, eqIndex).trim();
      if (key.isEmpty || !RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(key)) {
        continue;
      }
      final rawValue = line.substring(eqIndex + 1).trim();
      result[key] = _parseDotEnvValue(rawValue);
    }
    return result;
  }

  static String _parseDotEnvValue(String raw) {
    if (raw.isEmpty) {
      return '';
    }
    if (raw.startsWith('"')) {
      final end = _findClosingQuote(raw, '"', allowEscapes: true);
      final inner = end >= 0 ? raw.substring(1, end) : raw.substring(1);
      return inner
          .replaceAll(r'\n', '\n')
          .replaceAll(r'\r', '\r')
          .replaceAll(r'\t', '\t')
          .replaceAll(r'\"', '"')
          .replaceAll(r'\\', r'\');
    }
    if (raw.startsWith("'")) {
      final end = _findClosingQuote(raw, "'", allowEscapes: false);
      return end >= 0 ? raw.substring(1, end) : raw.substring(1);
    }
    // Strip inline comment only when preceded by whitespace.
    for (var i = 1; i < raw.length; i++) {
      if (raw[i] == '#' && (raw[i - 1] == ' ' || raw[i - 1] == '\t')) {
        return raw.substring(0, i).trimRight();
      }
    }
    return raw;
  }

  static int _findClosingQuote(
    String value,
    String quote, {
    required bool allowEscapes,
  }) {
    var escaped = false;
    for (var i = 1; i < value.length; i++) {
      final ch = value[i];
      if (allowEscapes && escaped) {
        escaped = false;
        continue;
      }
      if (allowEscapes && ch == r'\') {
        escaped = true;
        continue;
      }
      if (ch == quote) {
        return i;
      }
    }
    return -1;
  }

  final Map<String, String> _env;
  final List<String> _errors = [];

  /// Returns the raw value for [key] or `null` if absent or blank.
  String? optionalString(String key, {String? defaultValue}) {
    final raw = _env[key]?.trim();
    if (raw == null || raw.isEmpty) {
      return defaultValue;
    }
    return raw;
  }

  /// Requires a non-empty string for [key]. Records an error if missing.
  String requireString(String key) {
    final value = optionalString(key);
    if (value == null) {
      _errors.add('Missing required environment variable: $key');
      return '';
    }
    return value;
  }

  /// Parses an optional integer for [key], validating optional bounds.
  int optionalInt(
    String key, {
    required int defaultValue,
    int? min,
    int? max,
  }) {
    final raw = optionalString(key);
    if (raw == null) {
      return defaultValue;
    }
    final parsed = int.tryParse(raw);
    if (parsed == null) {
      _errors.add('Environment variable $key must be an integer (got "$raw").');
      return defaultValue;
    }
    if (min != null && parsed < min) {
      _errors.add('Environment variable $key must be >= $min (got $parsed).');
    }
    if (max != null && parsed > max) {
      _errors.add('Environment variable $key must be <= $max (got $parsed).');
    }
    return parsed;
  }

  /// Parses a required integer for [key].
  int requireInt(String key, {int? min, int? max}) {
    final raw = optionalString(key);
    if (raw == null) {
      _errors.add('Missing required environment variable: $key');
      return 0;
    }
    return optionalInt(key, defaultValue: 0, min: min, max: max);
  }

  /// Parses an optional boolean (`true`/`false`/`1`/`0`).
  bool optionalBool(String key, {bool defaultValue = false}) {
    final raw = optionalString(key)?.toLowerCase();
    if (raw == null) {
      return defaultValue;
    }
    if (raw == 'true' || raw == '1') {
      return true;
    }
    if (raw == 'false' || raw == '0') {
      return false;
    }
    _errors.add(
      'Environment variable $key must be a boolean (true/false/1/0, got "$raw").',
    );
    return defaultValue;
  }

  /// Parses an optional duration in seconds.
  Duration optionalDurationSeconds(
    String key, {
    required Duration defaultValue,
    int minSeconds = 1,
  }) {
    final seconds = optionalInt(
      key,
      defaultValue: defaultValue.inSeconds,
      min: minSeconds,
    );
    return Duration(seconds: seconds);
  }

  /// Throws [ConfigValidationException] if any validation errors were recorded.
  void throwIfInvalid() {
    if (_errors.isNotEmpty) {
      throw ConfigValidationException(_errors);
    }
  }
}
