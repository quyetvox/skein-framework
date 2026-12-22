import 'dart:async';

import 'cancellation.dart';
import 'worker.dart';

/// Request-scoped view of a [Worker] that automatically enforces the owning
/// request's [CancellationToken] and [RequestDeadline].
///
/// Returned by `SkeinRequest.worker` so route handlers do not need to manually
/// pass `timeout: req.context.deadline.remaining` on every call.
class RequestWorker {
  /// Creates a [RequestWorker] bound to [_deadline] and [_token].
  const RequestWorker(this._worker, this._deadline, this._token);

  final Worker _worker;
  final RequestDeadline _deadline;
  final CancellationToken _token;

  /// Configured worker count (`0` means inline mode).
  int get workers => _worker.workers;

  /// Whether the underlying pool is currently ready to accept tasks.
  bool get isReady => _worker.isReady;

  /// Point-in-time metrics snapshot from the underlying [Worker] pool.
  WorkerMetricsSnapshot get metrics => _worker.metrics;

  /// Submits [task] to the underlying [Worker], checking cancellation and
  /// capping [timeout] by the request's remaining deadline.
  Future<R> run<A, R>(
    FutureOr<R> Function(A input) task,
    A input, {
    String? name,
    Duration? timeout,
    bool idempotent = false,
  }) {
    if (_token.isCancelled) {
      return Future<R>.error(OperationCancelledException(_token.reason!));
    }
    final remaining = _deadline.remaining;
    if (remaining == Duration.zero) {
      return Future<R>.error(
        const WorkerTimeout('Request deadline already expired.'),
      );
    }
    final effectiveTimeout =
        (timeout == null || remaining < timeout) ? remaining : timeout;
    return _worker.run(
      task,
      input,
      name: name,
      timeout: effectiveTimeout,
      idempotent: idempotent,
    );
  }
}
