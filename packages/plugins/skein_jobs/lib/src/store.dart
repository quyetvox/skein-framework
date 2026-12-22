import 'dart:collection';

import 'models.dart';

/// Storage port for durable background jobs.
///
/// Production deployments should provide a PostgreSQL (`SKIP LOCKED`) or Redis
/// implementation from the host app.
abstract interface class JobStore {
  /// Enqueues a job. If [idempotencyKey] matches an existing active job, the
  /// existing job ID is returned without inserting a duplicate.
  Future<String> enqueue({
    required String name,
    required String payloadJson,
    required int maxAttempts,
    required DateTime availableAt,
    String? idempotencyKey,
  });

  /// Atomically claims up to [limit] due jobs as of [now] and leases them for
  /// [visibilityTimeout].
  Future<List<JobEnvelope>> claim({
    required int limit,
    required DateTime now,
    required Duration visibilityTimeout,
  });

  /// Marks [jobId] as completed and removes it from active processing.
  Future<void> ack(String jobId);

  /// Releases [jobId] to be retried at [nextAvailableAt] with [error] recorded.
  Future<void> retry(
    String jobId, {
    required DateTime nextAvailableAt,
    required String error,
  });

  /// Moves [jobId] permanently to dead-letter storage with [error] recorded.
  Future<void> moveToDeadLetter(String jobId, {required String error});
}

/// Bounded in-memory [JobStore] for local development and deterministic tests.
///
/// Jobs stored here are lost when the process restarts.
class InMemoryJobStore implements JobStore {
  /// Creates an [InMemoryJobStore].
  InMemoryJobStore({
    this.maxPendingJobs = 10000,
    this.maxDeadLetterJobs = 1000,
  });

  /// Maximum number of active jobs kept in memory.
  final int maxPendingJobs;

  /// Maximum number of dead-letter records retained (oldest dropped first).
  final int maxDeadLetterJobs;

  final Map<String, JobEnvelope> _jobs = <String, JobEnvelope>{};
  final Map<String, String> _idempotencyIndex = <String, String>{};
  final Queue<JobEnvelope> _deadLetters = Queue<JobEnvelope>();
  int _seq = 0;

  /// Number of pending or currently leased jobs.
  int get pendingCount => _jobs.length;

  /// Snapshot of jobs moved to the dead-letter queue.
  List<JobEnvelope> get deadLetters => List.unmodifiable(_deadLetters);

  @override
  Future<String> enqueue({
    required String name,
    required String payloadJson,
    required int maxAttempts,
    required DateTime availableAt,
    String? idempotencyKey,
  }) async {
    if (idempotencyKey != null) {
      final existingId = _idempotencyIndex[idempotencyKey];
      if (existingId != null && _jobs.containsKey(existingId)) {
        return existingId;
      }
    }
    if (_jobs.length >= maxPendingJobs) {
      throw StateError('Job queue is full (maxPendingJobs=$maxPendingJobs).');
    }
    _seq++;
    final id = 'job-$_seq';
    final now = DateTime.now().toUtc();
    _jobs[id] = JobEnvelope(
      id: id,
      name: name,
      payloadJson: payloadJson,
      attempts: 0,
      maxAttempts: maxAttempts,
      availableAt: availableAt.toUtc(),
      createdAt: now,
      idempotencyKey: idempotencyKey,
    );
    if (idempotencyKey != null) {
      _idempotencyIndex[idempotencyKey] = id;
    }
    return id;
  }

  @override
  Future<List<JobEnvelope>> claim({
    required int limit,
    required DateTime now,
    required Duration visibilityTimeout,
  }) async {
    if (limit <= 0) {
      return const [];
    }
    final utcNow = now.toUtc();
    final claimed = <JobEnvelope>[];
    final lockUntil = utcNow.add(visibilityTimeout);

    for (final entry in _jobs.entries.toList()) {
      if (claimed.length >= limit) {
        break;
      }
      final job = entry.value;
      final isDue = !job.availableAt.isAfter(utcNow);
      final leaseExpired =
          job.lockedUntil == null || !job.lockedUntil!.isAfter(utcNow);
      if (isDue && leaseExpired) {
        final next = JobEnvelope(
          id: job.id,
          name: job.name,
          payloadJson: job.payloadJson,
          attempts: job.attempts + 1,
          maxAttempts: job.maxAttempts,
          availableAt: job.availableAt,
          createdAt: job.createdAt,
          idempotencyKey: job.idempotencyKey,
          lockedUntil: lockUntil,
          lastError: job.lastError,
        );
        _jobs[job.id] = next;
        claimed.add(next);
      }
    }
    return claimed;
  }

  @override
  Future<void> ack(String jobId) async {
    final removed = _jobs.remove(jobId);
    if (removed?.idempotencyKey != null) {
      _idempotencyIndex.remove(removed!.idempotencyKey);
    }
  }

  @override
  Future<void> retry(
    String jobId, {
    required DateTime nextAvailableAt,
    required String error,
  }) async {
    final job = _jobs[jobId];
    if (job == null) {
      return;
    }
    _jobs[jobId] = JobEnvelope(
      id: job.id,
      name: job.name,
      payloadJson: job.payloadJson,
      attempts: job.attempts,
      maxAttempts: job.maxAttempts,
      availableAt: nextAvailableAt.toUtc(),
      createdAt: job.createdAt,
      idempotencyKey: job.idempotencyKey,
      lockedUntil: null,
      lastError: error,
    );
  }

  @override
  Future<void> moveToDeadLetter(
    String jobId, {
    required String error,
  }) async {
    final job = _jobs.remove(jobId);
    if (job == null) {
      return;
    }
    if (job.idempotencyKey != null) {
      _idempotencyIndex.remove(job.idempotencyKey);
    }
    while (_deadLetters.length >= maxDeadLetterJobs) {
      _deadLetters.removeFirst();
    }
    _deadLetters.addLast(
      JobEnvelope(
        id: job.id,
        name: job.name,
        payloadJson: job.payloadJson,
        attempts: job.attempts,
        maxAttempts: job.maxAttempts,
        availableAt: job.availableAt,
        createdAt: job.createdAt,
        idempotencyKey: job.idempotencyKey,
        lockedUntil: null,
        lastError: error,
      ),
    );
  }
}
