/// Default histogram buckets (in seconds) for HTTP request latency.
const List<double> defaultDurationBuckets = <double>[
  0.005,
  0.01,
  0.025,
  0.05,
  0.1,
  0.25,
  0.5,
  1.0,
  2.5,
  5.0,
  10.0,
];

/// Configuration for [MetricsModule] and [MetricsRegistry].
class MetricsConfig {
  /// Creates a [MetricsConfig] with safe defaults.
  MetricsConfig({
    this.path = '/metrics',
    this.maxRouteLabels = 256,
    List<double> durationBuckets = defaultDurationBuckets,
    this.bearerToken,
    this.exposeEndpoint = true,
    this.includeWorkerMetrics = true,
  }) : durationBuckets = List.unmodifiable(durationBuckets) {
    if (!path.startsWith('/')) {
      throw ArgumentError.value(path, 'path', 'Must start with "/".');
    }
    if (maxRouteLabels <= 0) {
      throw ArgumentError.value(
        maxRouteLabels,
        'maxRouteLabels',
        'Must be greater than 0.',
      );
    }
    if (this.durationBuckets.isEmpty) {
      throw ArgumentError.value(
        durationBuckets,
        'durationBuckets',
        'Must not be empty.',
      );
    }
    var prev = 0.0;
    for (final bucket in this.durationBuckets) {
      if (bucket <= prev || bucket.isNaN || bucket.isInfinite) {
        throw ArgumentError.value(
          durationBuckets,
          'durationBuckets',
          'Buckets must be finite, positive, and strictly ascending.',
        );
      }
      prev = bucket;
    }
    if (bearerToken != null && bearerToken!.isEmpty) {
      throw ArgumentError.value(
        bearerToken,
        'bearerToken',
        'Must be null or non-empty.',
      );
    }
  }

  /// HTTP path where Prometheus metrics are served when [exposeEndpoint] is true.
  final String path;

  /// Maximum distinct `route` label values tracked before folding unseen
  /// values into `overflow` (cardinality DoS protection).
  final int maxRouteLabels;

  /// Strictly ascending histogram bucket upper bounds in seconds.
  final List<double> durationBuckets;

  /// Optional bearer token required on the metrics endpoint.
  ///
  /// When `null`, callers should still restrict [path] at the reverse proxy or
  /// expose metrics on an internal network only.
  final String? bearerToken;

  /// Whether [MetricsModule] registers a `GET` route at [path].
  final bool exposeEndpoint;

  /// Whether `skein_worker_*` metrics from `SkeinApp.worker.metrics` are included.
  final bool includeWorkerMetrics;
}
