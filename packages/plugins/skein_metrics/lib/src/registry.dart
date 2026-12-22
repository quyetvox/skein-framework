import 'package:skein/skein.dart';

import 'config.dart';

/// Prometheus text-exposition content type (`version=0.0.4`).
const String prometheusContentType = 'text/plain; version=0.0.4; charset=utf-8';

class _HistogramState {
  _HistogramState(int bucketCount)
      : bucketCounts = List<int>.filled(bucketCount, 0);

  final List<int> bucketCounts;
  int count = 0;
  double sum = 0.0;

  void observe(double seconds, List<double> bounds) {
    count++;
    sum += seconds;
    for (var i = 0; i < bounds.length; i++) {
      if (seconds <= bounds[i]) {
        bucketCounts[i]++;
      }
    }
  }
}

/// Per-application metrics collector rendering Prometheus text format 0.0.4.
///
/// Every [SkeinApp] owns its own [MetricsRegistry] instance; no process-global
/// state is shared.
class MetricsRegistry {
  /// Creates a [MetricsRegistry] configured by [config].
  MetricsRegistry({MetricsConfig? config}) : config = config ?? MetricsConfig();

  /// Active configuration.
  final MetricsConfig config;

  final Set<String> _knownRoutes = <String>{};
  final Map<String, int> _requestCounters = <String, int>{};
  final Map<String, _HistogramState> _durationHistograms =
      <String, _HistogramState>{};

  int Function()? _inFlightProvider;
  WorkerMetricsSnapshot Function()? _workerMetricsProvider;

  /// Number of distinct `route` label values currently tracked (excluding
  /// `overflow`).
  int get trackedRouteCount => _knownRoutes.length;

  /// Binds live gauge providers from the owning [SkeinApp].
  void attachProviders({
    int Function()? inFlightProvider,
    WorkerMetricsSnapshot Function()? workerMetricsProvider,
  }) {
    _inFlightProvider = inFlightProvider;
    _workerMetricsProvider = workerMetricsProvider;
  }

  /// Records a completed HTTP request event emitted by `SkeinApp`.
  void record(RequestMetricsEvent event) {
    final method = _sanitizeLabel(event.method.toUpperCase());
    final route = _boundRouteLabel(event.routePattern ?? 'unmatched');
    final status = event.statusCode.toString();

    final counterKey = '$method\x00$route\x00$status';
    _requestCounters[counterKey] = (_requestCounters[counterKey] ?? 0) + 1;

    final histKey = '$method\x00$route';
    final hist = _durationHistograms.putIfAbsent(
      histKey,
      () => _HistogramState(config.durationBuckets.length),
    );
    final seconds =
        event.duration.inMicroseconds / Duration.microsecondsPerSecond;
    hist.observe(seconds < 0 ? 0.0 : seconds, config.durationBuckets);
  }

  String _boundRouteLabel(String rawRoute) {
    if (_knownRoutes.contains(rawRoute)) {
      return rawRoute;
    }
    if (_knownRoutes.length < config.maxRouteLabels) {
      _knownRoutes.add(rawRoute);
      return rawRoute;
    }
    return 'overflow';
  }

  /// Renders all collected metrics in Prometheus text exposition format 0.0.4.
  String renderPrometheus() {
    final buf = StringBuffer();

    buf.writeln(
        '# HELP skein_http_requests_total Total HTTP requests handled.');
    buf.writeln('# TYPE skein_http_requests_total counter');
    final counterKeys = _requestCounters.keys.toList()..sort();
    for (final key in counterKeys) {
      final parts = key.split('\x00');
      final method = _escapeLabelValue(parts[0]);
      final route = _escapeLabelValue(parts[1]);
      final status = _escapeLabelValue(parts[2]);
      buf.writeln(
        'skein_http_requests_total{method="$method",route="$route",status="$status"} ${_requestCounters[key]}',
      );
    }

    buf.writeln(
        '# HELP skein_http_request_duration_seconds HTTP request duration in seconds.');
    buf.writeln('# TYPE skein_http_request_duration_seconds histogram');
    final histKeys = _durationHistograms.keys.toList()..sort();
    for (final key in histKeys) {
      final parts = key.split('\x00');
      final method = _escapeLabelValue(parts[0]);
      final route = _escapeLabelValue(parts[1]);
      final hist = _durationHistograms[key]!;
      final baseLabels = 'method="$method",route="$route"';
      for (var i = 0; i < config.durationBuckets.length; i++) {
        final le = _formatFloat(config.durationBuckets[i]);
        buf.writeln(
          'skein_http_request_duration_seconds_bucket{$baseLabels,le="$le"} ${hist.bucketCounts[i]}',
        );
      }
      buf.writeln(
        'skein_http_request_duration_seconds_bucket{$baseLabels,le="+Inf"} ${hist.count}',
      );
      buf.writeln(
        'skein_http_request_duration_seconds_sum{$baseLabels} ${_formatFloat(hist.sum)}',
      );
      buf.writeln(
        'skein_http_request_duration_seconds_count{$baseLabels} ${hist.count}',
      );
    }

    final inFlight = _inFlightProvider?.call();
    if (inFlight != null) {
      buf.writeln(
          '# HELP skein_http_in_flight HTTP requests currently in flight.');
      buf.writeln('# TYPE skein_http_in_flight gauge');
      buf.writeln('skein_http_in_flight $inFlight');
    }

    if (config.includeWorkerMetrics) {
      final wm = _workerMetricsProvider?.call();
      if (wm != null) {
        _writeGauge(buf, 'skein_worker_configured',
            'Configured worker isolates.', wm.workersConfigured);
        _writeGauge(buf, 'skein_worker_ready', 'Ready worker isolates.',
            wm.workersReady);
        _writeGauge(
            buf, 'skein_worker_busy', 'Busy worker isolates.', wm.workersBusy);
        _writeGauge(buf, 'skein_worker_queue_depth',
            'Tasks waiting in the worker queue.', wm.queueDepth);
        _writeGauge(buf, 'skein_worker_queued_bytes',
            'Estimated bytes waiting in the worker queue.', wm.queuedBytes);
        _writeCounter(buf, 'skein_worker_tasks_submitted_total',
            'Total worker tasks submitted.', wm.totalSubmitted);
        _writeCounter(buf, 'skein_worker_tasks_completed_total',
            'Total worker tasks completed.', wm.totalCompleted);
        _writeCounter(buf, 'skein_worker_tasks_rejected_total',
            'Total worker tasks rejected.', wm.totalRejected);
        _writeCounter(buf, 'skein_worker_tasks_queue_timeout_total',
            'Total worker tasks timed out in queue.', wm.totalQueueTimeouts);
        _writeCounter(
            buf,
            'skein_worker_tasks_timeout_total',
            'Total worker tasks timed out during execution.',
            wm.totalTaskTimeouts);
        _writeCounter(buf, 'skein_worker_tasks_failed_total',
            'Total worker tasks failed.', wm.totalFailed);
        _writeCounter(buf, 'skein_worker_tasks_retries_total',
            'Total worker task retries.', wm.totalRetries);
        _writeCounter(buf, 'skein_worker_restarts_total',
            'Total worker isolate restarts.', wm.totalWorkerRestarts);
      }
    }

    return buf.toString();
  }

  static void _writeGauge(
      StringBuffer buf, String name, String help, int value) {
    buf.writeln('# HELP $name $help');
    buf.writeln('# TYPE $name gauge');
    buf.writeln('$name $value');
  }

  static void _writeCounter(
      StringBuffer buf, String name, String help, int value) {
    buf.writeln('# HELP $name $help');
    buf.writeln('# TYPE $name counter');
    buf.writeln('$name $value');
  }

  static String _sanitizeLabel(String value) =>
      value.isEmpty ? 'unknown' : value;

  static String _escapeLabelValue(String value) {
    return value
        .replaceAll(r'\', r'\\')
        .replaceAll('"', r'\"')
        .replaceAll('\n', r'\n');
  }

  static String _formatFloat(double value) {
    if (value == value.truncateToDouble()) {
      return value.toStringAsFixed(1);
    }
    return value.toString();
  }
}
