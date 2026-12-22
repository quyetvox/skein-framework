/// Distributed lock port preventing duplicate scheduled executions across
/// multiple application replicas.
///
/// Production multi-replica deployments should provide a PostgreSQL advisory
/// lock or Redis lock adapter from the host app.
abstract interface class SchedulerLock {
  /// Attempts to acquire a lock for [jobName] lasting [ttl].
  ///
  /// Returns `true` if this instance should execute the scheduled run.
  Future<bool> tryAcquire(String jobName, Duration ttl);

  /// Releases the lock for [jobName].
  Future<void> release(String jobName);
}

/// Default single-instance lock that always grants execution.
class NoopSchedulerLock implements SchedulerLock {
  /// Creates a [NoopSchedulerLock].
  const NoopSchedulerLock();

  @override
  Future<bool> tryAcquire(String jobName, Duration ttl) async => true;

  @override
  Future<void> release(String jobName) async {}
}

/// In-memory TTL lock for tests and single-process simulations.
class InMemorySchedulerLock implements SchedulerLock {
  /// Creates an [InMemorySchedulerLock].
  InMemorySchedulerLock({DateTime Function()? clock})
      : _clock = clock ?? _defaultClock;

  static DateTime _defaultClock() => DateTime.now().toUtc();

  final DateTime Function() _clock;
  final Map<String, DateTime> _leases = <String, DateTime>{};

  @override
  Future<bool> tryAcquire(String jobName, Duration ttl) async {
    final now = _clock().toUtc();
    final existing = _leases[jobName];
    if (existing != null && existing.isAfter(now)) {
      return false;
    }
    _leases[jobName] = now.add(ttl);
    return true;
  }

  @override
  Future<void> release(String jobName) async {
    _leases.remove(jobName);
  }
}
