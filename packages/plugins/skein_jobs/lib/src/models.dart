import 'dart:convert';

/// Configuration for [JobRunner] polling, retries, payload bounds, and
/// graceful shutdown.
class JobConfig {
  /// Creates a [JobConfig] with conservative defaults.
  JobConfig({
    this.pollInterval = const Duration(milliseconds: 500),
    this.concurrency = 4,
    this.visibilityTimeout = const Duration(seconds: 30),
    this.shutdownTimeout = const Duration(seconds: 5),
    this.maxAttempts = 3,
    this.baseBackoff = const Duration(seconds: 1),
    this.maxBackoff = const Duration(minutes: 1),
    this.maxPayloadBytes = 64 * 1024,
    this.autoStart = true,
  }) {
    if (pollInterval <= Duration.zero) {
      throw ArgumentError.value(
          pollInterval, 'pollInterval', 'Must be positive.');
    }
    if (concurrency <= 0) {
      throw ArgumentError.value(
          concurrency, 'concurrency', 'Must be greater than 0.');
    }
    if (visibilityTimeout <= Duration.zero) {
      throw ArgumentError.value(
          visibilityTimeout, 'visibilityTimeout', 'Must be positive.');
    }
    if (shutdownTimeout < Duration.zero) {
      throw ArgumentError.value(
          shutdownTimeout, 'shutdownTimeout', 'Must not be negative.');
    }
    if (maxAttempts <= 0) {
      throw ArgumentError.value(
          maxAttempts, 'maxAttempts', 'Must be greater than 0.');
    }
    if (baseBackoff <= Duration.zero) {
      throw ArgumentError.value(
          baseBackoff, 'baseBackoff', 'Must be positive.');
    }
    if (maxBackoff < baseBackoff) {
      throw ArgumentError.value(
          maxBackoff, 'maxBackoff', 'Must be >= baseBackoff.');
    }
    if (maxPayloadBytes <= 0) {
      throw ArgumentError.value(
          maxPayloadBytes, 'maxPayloadBytes', 'Must be greater than 0.');
    }
  }

  /// Delay between polls when no jobs were claimed.
  final Duration pollInterval;

  /// Maximum number of jobs executed concurrently on this instance.
  final int concurrency;

  /// Lease duration granted when a job is claimed so crashed workers do not
  /// strand jobs forever.
  final Duration visibilityTimeout;

  /// Maximum wait time during graceful shutdown for in-flight jobs to finish.
  final Duration shutdownTimeout;

  /// Default maximum attempts before moving a job to the dead-letter queue.
  final int maxAttempts;

  /// Initial exponential retry backoff delay.
  final Duration baseBackoff;

  /// Upper bound for exponential retry backoff delay.
  final Duration maxBackoff;

  /// Maximum UTF-8 JSON payload size allowed when enqueueing a job.
  final int maxPayloadBytes;

  /// Whether [JobsModule.boot] starts the poll loop automatically.
  final bool autoStart;
}

/// Immutable snapshot of a queued or claimed background job.
class JobEnvelope {
  /// Creates a [JobEnvelope].
  const JobEnvelope({
    required this.id,
    required this.name,
    required this.payloadJson,
    required this.attempts,
    required this.maxAttempts,
    required this.availableAt,
    required this.createdAt,
    this.idempotencyKey,
    this.lockedUntil,
    this.lastError,
  });

  /// Unique job identifier.
  final String id;

  /// Logical handler name (for example `email.send`).
  final String name;

  /// Serialized JSON object payload.
  final String payloadJson;

  /// Number of times this job has been claimed (1-based during execution).
  final int attempts;

  /// Maximum attempts allowed before moving to dead-letter storage.
  final int maxAttempts;

  /// Earliest UTC timestamp when the job is eligible to be claimed.
  final DateTime availableAt;

  /// UTC timestamp when the job was enqueued.
  final DateTime createdAt;

  /// Optional deduplication key scoped to the [JobStore].
  final String? idempotencyKey;

  /// UTC expiry time of the current worker lease, if claimed.
  final DateTime? lockedUntil;

  /// Sanitized error message from the most recent failed attempt, if any.
  final String? lastError;

  /// Decodes [payloadJson] as a `Map<String, Object?>`.
  Map<String, Object?> decodePayload() {
    final decoded = jsonDecode(payloadJson);
    if (decoded is Map<String, Object?>) {
      return decoded;
    }
    throw FormatException(
        'Job payload for "$name" ($id) is not a JSON object.');
  }
}
