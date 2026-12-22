import 'dart:convert';
import 'dart:io';

import 'package:skein/skein.dart';

import 'config.dart';
import 'registry.dart';

/// [SkeinModule] that registers a per-application [MetricsRegistry], hooks into
/// `SkeinApp.addRequestObserver`, and optionally exposes a Prometheus scrape
/// endpoint.
class MetricsModule extends SkeinModule {
  /// Creates a [MetricsModule] with optional [config].
  MetricsModule({MetricsConfig? config})
      : config = config ?? MetricsConfig(),
        registry = MetricsRegistry(config: config);

  /// Module configuration.
  final MetricsConfig config;

  /// Per-application metrics registry owned by this module.
  final MetricsRegistry registry;

  @override
  String get name => 'skein_metrics';

  @override
  void register(Container container) {
    container.registerSingleton<MetricsRegistry>(registry);
  }

  @override
  void boot(SkeinApp app) {
    registry.attachProviders(
      inFlightProvider: () => app.inFlightRequests,
      workerMetricsProvider:
          config.includeWorkerMetrics ? () => app.worker.metrics : null,
    );
    app.addRequestObserver(registry.record);

    if (config.exposeEndpoint) {
      app.router.get(config.path, _handleScrape);
    }
  }

  SkeinResponse _handleScrape(SkeinRequest req) {
    final expectedToken = config.bearerToken;
    if (expectedToken != null) {
      final header = req.headers.value(HttpHeaders.authorizationHeader);
      final provided = _extractBearer(header);
      if (provided == null || !_constantTimeEquals(provided, expectedToken)) {
        return SkeinResponse.problem(
          ProblemDetails(
            type: 'https://skein.dev/problems/unauthorized',
            title: 'Unauthorized',
            status: HttpStatus.unauthorized,
            detail: 'Valid bearer token required to access metrics.',
            instance: req.path,
          ),
          headers: const {
            HttpHeaders.wwwAuthenticateHeader: 'Bearer realm="metrics"',
          },
        );
      }
    }

    return SkeinResponse.bytes(
      utf8.encode(registry.renderPrometheus()),
      contentType: prometheusContentType,
    );
  }

  static String? _extractBearer(String? header) {
    if (header == null) {
      return null;
    }
    const prefix = 'Bearer ';
    if (header.length <= prefix.length) {
      return null;
    }
    if (header.substring(0, prefix.length).toLowerCase() != 'bearer ') {
      return null;
    }
    return header.substring(prefix.length).trim();
  }

  static bool _constantTimeEquals(String a, String b) {
    final aBytes = utf8.encode(a);
    final bBytes = utf8.encode(b);
    if (aBytes.length != bBytes.length) {
      return false;
    }
    var diff = 0;
    for (var i = 0; i < aBytes.length; i++) {
      diff |= aBytes[i] ^ bBytes[i];
    }
    return diff == 0;
  }
}
