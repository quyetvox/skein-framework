import 'dart:async';

import 'cancellation.dart';

/// Result of a single health or readiness check.
class HealthCheckResult {
  /// Creates a [HealthCheckResult].
  const HealthCheckResult({
    required this.healthy,
    this.details,
    this.duration = Duration.zero,
  });

  /// Creates a passing check result.
  const HealthCheckResult.ok([this.details])
      : healthy = true,
        duration = Duration.zero;

  /// Creates a failing check result.
  const HealthCheckResult.failed(this.details)
      : healthy = false,
        duration = Duration.zero;

  /// Whether this check passed.
  final bool healthy;

  /// Optional human-readable diagnostic detail.
  final String? details;

  /// Duration taken to run this check.
  final Duration duration;

  /// Returns a copy with [duration] recorded.
  HealthCheckResult withDuration(Duration elapsed) {
    return HealthCheckResult(
      healthy: healthy,
      details: details,
      duration: elapsed,
    );
  }

  /// Serializes this result to JSON.
  Map<String, Object?> toJson() => <String, Object?>{
        'status': healthy ? 'ok' : 'failed',
        if (details != null) 'details': details,
        'durationMs': duration.inMilliseconds,
      };
}

/// Callback that evaluates the health of a dependency (for example a DB pool).
typedef HealthCheck = FutureOr<HealthCheckResult> Function(
  CancellationToken token,
);

/// Aggregated health or readiness report.
class HealthReport {
  /// Creates a [HealthReport].
  const HealthReport({
    required this.healthy,
    required this.checks,
  });

  /// Overall status (`true` only if the app is ready and all checks pass).
  final bool healthy;

  /// Individual check results keyed by check name.
  final Map<String, HealthCheckResult> checks;

  /// Serializes this report to JSON.
  Map<String, Object?> toJson() => <String, Object?>{
        'status': healthy ? 'ok' : 'unavailable',
        if (checks.isNotEmpty)
          'checks': {
            for (final entry in checks.entries) entry.key: entry.value.toJson(),
          },
      };
}

/// Per-application registry managing liveness and readiness state.
class HealthRegistry {
  final Map<String, HealthCheck> _readinessChecks = {};
  bool _ready = false;

  /// Whether the application is currently accepting traffic.
  bool get isReady => _ready;

  /// Marks the application as ready to receive traffic.
  void markReady() {
    _ready = true;
  }

  /// Marks the application as not ready (for example during startup or
  /// graceful shutdown).
  void markNotReady() {
    _ready = false;
  }

  /// Registers a named readiness [check] (for example `'postgres'`).
  void registerReadinessCheck(String name, HealthCheck check) {
    _readinessChecks[name] = check;
  }

  /// Evaluates basic process liveness.
  HealthReport checkLiveness() {
    return const HealthReport(healthy: true, checks: {});
  }

  /// Evaluates readiness state and all registered readiness checks.
  Future<HealthReport> checkReadiness(CancellationToken token) async {
    if (!_ready) {
      return const HealthReport(
        healthy: false,
        checks: {
          'lifecycle': HealthCheckResult.failed('Application is not ready.'),
        },
      );
    }

    final results = <String, HealthCheckResult>{};
    var allHealthy = true;

    for (final entry in _readinessChecks.entries) {
      final sw = Stopwatch()..start();
      try {
        final result = await entry.value(token);
        sw.stop();
        results[entry.key] = result.withDuration(sw.elapsed);
        if (!result.healthy) {
          allHealthy = false;
        }
      } catch (e) {
        sw.stop();
        allHealthy = false;
        results[entry.key] = HealthCheckResult(
          healthy: false,
          details: e.toString(),
          duration: sw.elapsed,
        );
      }
    }

    return HealthReport(healthy: allHealthy, checks: results);
  }
}
