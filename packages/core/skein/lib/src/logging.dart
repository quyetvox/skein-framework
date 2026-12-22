import 'dart:convert';
import 'dart:io';

/// Severity levels for structured logging.
enum LogLevel {
  /// Verbose diagnostic logs.
  debug,

  /// Normal operational events.
  info,

  /// Recoverable or unexpected conditions.
  warning,

  /// Failures and unhandled errors.
  error,
}

/// A structured log entry emitted by Skein Core or application handlers.
class LogRecord {
  /// Creates a [LogRecord].
  LogRecord({
    required this.level,
    required this.message,
    DateTime? timestamp,
    this.requestId,
    this.instanceName,
    this.fields = const {},
    this.error,
    this.stackTrace,
  }) : timestamp = (timestamp ?? DateTime.now()).toUtc();

  /// UTC timestamp of the log event.
  final DateTime timestamp;

  /// Severity level.
  final LogLevel level;

  /// Human-readable log message.
  final String message;

  /// Optional correlation / request ID.
  final String? requestId;

  /// Optional application instance identifier.
  final String? instanceName;

  /// Structured metadata fields.
  final Map<String, Object?> fields;

  /// Associated error object, if any.
  final Object? error;

  /// Associated stack trace, if any.
  final StackTrace? stackTrace;

  /// Converts this record to a JSON-encodable map, redacting sensitive keys.
  Map<String, Object?> toJson({
    Set<String> redactedKeys = defaultRedactedKeys,
  }) {
    final sanitizedFields = <String, Object?>{};
    for (final entry in fields.entries) {
      final lower = entry.key.toLowerCase();
      sanitizedFields[entry.key] =
          redactedKeys.contains(lower) ? '[REDACTED]' : entry.value;
    }

    return <String, Object?>{
      'timestamp': timestamp.toIso8601String(),
      'level': level.name,
      'message': message,
      if (instanceName != null) 'instance': instanceName,
      if (requestId != null) 'requestId': requestId,
      if (sanitizedFields.isNotEmpty) 'fields': sanitizedFields,
      if (error != null) 'error': error.toString(),
      if (stackTrace != null) 'stackTrace': stackTrace.toString(),
    };
  }

  /// Default keys automatically redacted in structured JSON logs.
  static const Set<String> defaultRedactedKeys = {
    'authorization',
    'password',
    'secret',
    'token',
    'api_key',
    'apikey',
    'cookie',
    'set-cookie',
  };
}

/// Extension point for structured application logging.
abstract class SkeinLogger {
  /// Emits a structured [LogRecord].
  void log(LogRecord record);
}

/// Silent logger implementation useful as a zero-overhead default or in tests.
class NoopLogger implements SkeinLogger {
  /// Creates a [NoopLogger].
  const NoopLogger();

  @override
  void log(LogRecord record) {}
}

/// In-memory logger that captures emitted [LogRecord]s (useful for testing and
/// instance isolation verification).
class MemoryLogger implements SkeinLogger {
  /// Captured log records in emission order.
  final List<LogRecord> records = [];

  @override
  void log(LogRecord record) {
    records.add(record);
  }
}

/// Structured JSON-lines console logger.
class JsonConsoleLogger implements SkeinLogger {
  /// Creates a [JsonConsoleLogger].
  JsonConsoleLogger({
    this.minLevel = LogLevel.info,
    IOSink? sink,
    this.redactedKeys = LogRecord.defaultRedactedKeys,
  }) : _sink = sink ?? stdout;

  /// Minimum severity level to emit.
  final LogLevel minLevel;

  /// Keys whose values are replaced with `[REDACTED]`.
  final Set<String> redactedKeys;

  final IOSink _sink;

  @override
  void log(LogRecord record) {
    if (record.level.index < minLevel.index) {
      return;
    }
    _sink.writeln(jsonEncode(record.toJson(redactedKeys: redactedKeys)));
  }
}

/// Request-scoped logger that automatically attaches [requestId] and
/// [instanceName] to every emitted record.
class ScopedLogger {
  /// Creates a [ScopedLogger].
  const ScopedLogger({
    required SkeinLogger sink,
    this.requestId,
    this.instanceName,
  }) : _sink = sink;

  final SkeinLogger _sink;

  /// Correlation ID attached to all logs emitted through this logger.
  final String? requestId;

  /// Application instance identifier attached to all logs.
  final String? instanceName;

  /// Logs a `debug` message.
  void debug(String message, {Map<String, Object?> fields = const {}}) {
    _emit(LogLevel.debug, message, fields: fields);
  }

  /// Logs an `info` message.
  void info(String message, {Map<String, Object?> fields = const {}}) {
    _emit(LogLevel.info, message, fields: fields);
  }

  /// Logs a `warning` message.
  void warning(
    String message, {
    Map<String, Object?> fields = const {},
    Object? error,
  }) {
    _emit(LogLevel.warning, message, fields: fields, error: error);
  }

  /// Logs an `error` message.
  void error(
    String message, {
    Map<String, Object?> fields = const {},
    Object? error,
    StackTrace? stackTrace,
  }) {
    _emit(
      LogLevel.error,
      message,
      fields: fields,
      error: error,
      stackTrace: stackTrace,
    );
  }

  void _emit(
    LogLevel level,
    String message, {
    Map<String, Object?> fields = const {},
    Object? error,
    StackTrace? stackTrace,
  }) {
    _sink.log(
      LogRecord(
        level: level,
        message: message,
        requestId: requestId,
        instanceName: instanceName,
        fields: fields,
        error: error,
        stackTrace: stackTrace,
      ),
    );
  }
}

/// Telemetry event emitted after each HTTP request completes.
class RequestMetricsEvent {
  /// Creates a [RequestMetricsEvent].
  const RequestMetricsEvent({
    required this.requestId,
    required this.method,
    required this.path,
    required this.statusCode,
    required this.duration,
    this.routePattern,
    this.instanceName,
    this.error,
  });

  /// Request correlation ID.
  final String requestId;

  /// HTTP method.
  final String method;

  /// Request path.
  final String path;

  /// Matched router pattern (for example `/users/:id`), or `null` when no
  /// route matched (such as `404` or `405`).
  ///
  /// Observability plugins should prefer this over raw [path] to avoid
  /// high-cardinality metric labels.
  final String? routePattern;

  /// HTTP status code written to the client.
  final int statusCode;

  /// Total elapsed handling time.
  final Duration duration;

  /// Optional application instance name.
  final String? instanceName;

  /// Uncaught error, if any.
  final Object? error;
}

/// Instrumentation hook invoked when an HTTP request finishes.
typedef RequestObserver = void Function(RequestMetricsEvent event);
