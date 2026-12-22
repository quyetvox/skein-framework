import 'cancellation.dart';
import 'logging.dart';

/// Typed key for storing and retrieving per-request values in [RequestContext].
///
/// Using identity-based [ContextKey]s prevents collisions between independent
/// plugins (for example `skein_auth` storing an authenticated principal).
class ContextKey<T extends Object> {
  /// Creates a [ContextKey] with a human-readable [name] for debugging.
  const ContextKey(this.name);

  /// Descriptive name for diagnostics.
  final String name;

  @override
  String toString() => 'ContextKey<$T>($name)';
}

/// Per-request metadata, cancellation/deadline signals, scoped logger, and
/// plugin-extensible typed attributes.
class RequestContext {
  /// Creates a [RequestContext].
  RequestContext({
    required this.requestId,
    required this.startedAt,
    required this.deadline,
    required this.cancellationToken,
    required this.logger,
    Map<ContextKey<Object>, Object>? attributes,
  }) : _attributes = Map<ContextKey<Object>, Object>.of(attributes ?? const {});

  /// Correlation ID for this request.
  final String requestId;

  /// UTC timestamp when the request entered the application pipeline.
  final DateTime startedAt;

  /// Deadline for handling this request.
  final RequestDeadline deadline;

  /// Cooperative cancellation token for this request.
  final CancellationToken cancellationToken;

  /// Structured logger pre-bound with [requestId] and instance metadata.
  final ScopedLogger logger;

  final Map<ContextKey<Object>, Object> _attributes;

  /// Reads a typed attribute stored under [key], or `null` if absent.
  T? get<T extends Object>(ContextKey<T> key) => _attributes[key] as T?;

  /// Returns a copy of this context with [key] set to [value].
  RequestContext withValue<T extends Object>(ContextKey<T> key, T value) {
    return RequestContext(
      requestId: requestId,
      startedAt: startedAt,
      deadline: deadline,
      cancellationToken: cancellationToken,
      logger: logger,
      attributes: {..._attributes, key: value},
    );
  }
}
