import 'dart:convert';
import 'dart:io';

import 'package:skein/skein.dart';

/// Phase 1 exploratory HTTP baseline benchmark (pure Dart, zero external tools).
///
/// Run from `packages/skein`:
///   dart run ../../tool/benchmark.dart
Future<void> main() async {
  final app = SkeinApp();
  app.router.get('/text', (_) => SkeinResponse.text('ok'));
  app.router.get(
    '/json/:id',
    (req) => SkeinResponse.json({'id': req.param('id'), 'ok': true}),
  );

  final server = await app.start(port: 0);
  final client = HttpClient()..maxConnectionsPerHost = 16;

  try {
    await _runCase(
      client,
      'GET /text (plain text)',
      Uri.parse('http://${server.address.host}:${server.port}/text'),
      warmup: 200,
      iterations: 2000,
      concurrency: 16,
    );
    await _runCase(
      client,
      'GET /json/42 (path param + JSON)',
      Uri.parse('http://${server.address.host}:${server.port}/json/42'),
      warmup: 200,
      iterations: 2000,
      concurrency: 16,
    );
  } finally {
    client.close(force: true);
    await app.close(force: true);
  }
}

Future<void> _runCase(
  HttpClient client,
  String label,
  Uri url, {
  required int warmup,
  required int iterations,
  required int concurrency,
}) async {
  Future<void> hit() async {
    final req = await client.getUrl(url);
    final res = await req.close();
    await utf8.decodeStream(res);
  }

  for (var i = 0; i < warmup; i++) {
    await hit();
  }

  final latenciesUs = <int>[];
  var remaining = iterations;
  final totalSw = Stopwatch()..start();

  Future<void> worker() async {
    while (true) {
      if (remaining <= 0) {
        return;
      }
      remaining--;
      final sw = Stopwatch()..start();
      await hit();
      sw.stop();
      latenciesUs.add(sw.elapsedMicroseconds);
    }
  }

  await Future.wait(List.generate(concurrency, (_) => worker()));
  totalSw.stop();

  latenciesUs.sort();
  final rps = iterations / (totalSw.elapsedMicroseconds / 1e6);
  final p50 = latenciesUs[(latenciesUs.length * 0.50).floor()] / 1000.0;
  final p95 = latenciesUs[(latenciesUs.length * 0.95).floor()] / 1000.0;
  final p99 = latenciesUs[(latenciesUs.length * 0.99).floor()] / 1000.0;

  stdout.writeln(
    '$label: ${rps.toStringAsFixed(0)} req/s | '
    'p50=${p50.toStringAsFixed(2)}ms '
    'p95=${p95.toStringAsFixed(2)}ms '
    'p99=${p99.toStringAsFixed(2)}ms '
    '(n=$iterations, c=$concurrency, Dart ${Platform.version.split(' ').first})',
  );
}
