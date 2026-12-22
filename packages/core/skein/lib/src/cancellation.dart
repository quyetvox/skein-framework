import 'dart:async';

/// Reason why a request or operation was cancelled.
enum CancellationReason {
  /// The request exceeded its configured deadline or timeout.
  timeout,

  /// The client closed the connection before completion.
  clientDisconnected,

  /// The server initiated shutdown and the drain window expired.
  serverShutdown,

  /// Cancelled explicitly by application or test code.
  manual,
}

/// Thrown when a cooperative operation observes cancellation.
class OperationCancelledException implements Exception {
  /// Creates an [OperationCancelledException] for [reason].
  const OperationCancelledException(this.reason);

  /// The reason cancellation was triggered.
  final CancellationReason reason;

  @override
  String toString() => 'OperationCancelledException(${reason.name})';
}

/// Immutable deadline for a request or downstream operation.
class RequestDeadline {
  /// Creates a [RequestDeadline] expiring at UTC [expiresAt].
  RequestDeadline(DateTime expiresAt) : expiresAt = expiresAt.toUtc();

  /// Creates a [RequestDeadline] relative to now (UTC) plus [timeout].
  factory RequestDeadline.fromTimeout(Duration timeout) {
    return RequestDeadline(DateTime.now().toUtc().add(timeout));
  }

  /// UTC timestamp when the deadline expires.
  final DateTime expiresAt;

  /// Remaining time until [expiresAt], clamped to [Duration.zero].
  Duration get remaining {
    final diff = expiresAt.difference(DateTime.now().toUtc());
    return diff.isNegative ? Duration.zero : diff;
  }

  /// Whether the deadline has already passed.
  bool get isExpired => !DateTime.now().toUtc().isBefore(expiresAt);
}

/// Read-only cooperative cancellation signal propagated through request
/// handlers, database adapters, and plugins.
///
/// Note: Cancellation in Dart is cooperative. Downstream drivers that do not
/// support interrupting in-flight I/O cannot be forcibly stopped; they should
/// document whether cancellation aborts the underlying work or only ignores
/// the result.
class CancellationToken {
  CancellationToken._(this._source);

  final CancellationTokenSource _source;

  /// Whether cancellation has been requested.
  bool get isCancelled => _source.isCancelled;

  /// The cancellation reason, or `null` if not cancelled.
  CancellationReason? get reason => _source.reason;

  /// Completes with the [CancellationReason] if and when cancelled.
  Future<CancellationReason> get whenCancelled => _source.whenCancelled;

  /// Throws [OperationCancelledException] if this token is already cancelled.
  void throwIfCancelled() {
    final currentReason = _source.reason;
    if (currentReason != null) {
      throw OperationCancelledException(currentReason);
    }
  }

  /// Registers [callback] to be invoked when cancellation occurs.
  ///
  /// If already cancelled, [callback] is invoked immediately. Returns a
  /// function that unregisters the callback.
  void Function() onCancel(void Function(CancellationReason reason) callback) {
    return _source._addListener(callback);
  }
}

/// Owner of a [CancellationToken] responsible for triggering cancellation and
/// releasing listeners.
class CancellationTokenSource {
  /// Creates a [CancellationTokenSource].
  CancellationTokenSource() {
    token = CancellationToken._(this);
  }

  /// The read-only [CancellationToken] exposed to handlers and downstream code.
  late final CancellationToken token;

  final Completer<CancellationReason> _completer =
      Completer<CancellationReason>();
  final List<void Function(CancellationReason)> _listeners = [];
  CancellationReason? _reason;

  /// Whether cancellation has been triggered.
  bool get isCancelled => _reason != null;

  /// The reason cancellation was triggered, or `null` if active.
  CancellationReason? get reason => _reason;

  /// Future that completes when [cancel] is called.
  Future<CancellationReason> get whenCancelled => _completer.future;

  /// Cancels the token with [reason]. Calling [cancel] more than once is a no-op.
  void cancel(CancellationReason reason) {
    if (_reason != null) {
      return;
    }
    _reason = reason;
    if (!_completer.isCompleted) {
      _completer.complete(reason);
    }
    final snapshot = List<void Function(CancellationReason)>.of(_listeners);
    _listeners.clear();
    for (final listener in snapshot) {
      listener(reason);
    }
  }

  void Function() _addListener(
    void Function(CancellationReason reason) callback,
  ) {
    final current = _reason;
    if (current != null) {
      callback(current);
      return () {};
    }
    _listeners.add(callback);
    return () {
      _listeners.remove(callback);
    };
  }

  /// Releases registered callbacks without necessarily cancelling.
  void dispose() {
    _listeners.clear();
  }
}
