import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:image_resize_example/application/resize_use_case.dart';
import 'package:image_resize_example/infrastructure/offloaded_image_processor.dart';
import 'package:skein/skein.dart';
import 'package:skein_image/skein_image.dart';
import 'package:skein_image/tasks.dart';

import '../bin/routes.g.dart';

/// Reproducible benchmark matching `docs/benchmarks/worker-image-resize.md`:
/// - Input: synthetic `1920x1080` RGBA PNG
/// - Output: `800x450` lossy WebP (`quality: 80`), EXIF stripped
/// - HTTP load: 24 requests, concurrency = 6, concurrent `/healthz` every 15ms
/// - Modes: `workers=0` (inline), `workers=2`, `workers=4`
/// - Plus micro-benchmarks (Pure Dart vs Rust FFI, TransferableTypedData,
///   6x parallel `Isolate.run` vs `WorkerRuntime(4)`).
///
/// Usage:
///   dart run tool/benchmark.dart
///   dart run tool/benchmark.dart --json
Future<void> main(List<String> args) async {
  final asJson = args.contains('--json');
  final libPath = NativeImageLibrary.resolveLibraryPath();
  final inputPng = _generateSyntheticPng(width: 1920, height: 1080);

  if (!asJson) {
    stdout.writeln('=== Skein Image Resize Benchmark (Dec 21 Refactored) ===');
    stdout.writeln('Dart: ${Platform.version.split(' ').first}');
    stdout.writeln('CPUs: ${Platform.numberOfProcessors}');
    stdout.writeln('Native lib: $libPath');
    stdout.writeln(
      'Input: 1920x1080 RGBA PNG (${(inputPng.length / 1024).toStringAsFixed(1)} KiB)',
    );
    stdout.writeln('Output: 800x450 lossy WebP (q=80), EXIF stripped');
    stdout
        .writeln('HTTP load: 24 requests, concurrency=6, /healthz every 15ms');
    stdout.writeln();
  }

  // 1. Micro-benchmarks
  final micro = await _runMicroBenchmarks(inputPng, libPath);

  // 2. End-to-end HTTP benchmarks through the refactored Dart Frog-style routes
  final modes = <Map<String, Object?>>[];
  for (final workers in const [0, 2, 4]) {
    final res = await _runHttpBenchmark(
      workers: workers,
      inputPng: inputPng,
      libPath: libPath,
      totalRequests: 24,
      concurrency: 6,
    );
    modes.add(res);
  }

  if (asJson) {
    stdout.writeln(
      const JsonEncoder.withIndent('  ').convert(<String, Object?>{
        'date': DateTime.now().toIso8601String(),
        'dartVersion': Platform.version.split(' ').first,
        'processors': Platform.numberOfProcessors,
        'inputBytes': inputPng.length,
        'micro': micro,
        'httpModes': modes,
      }),
    );
    return;
  }

  stdout.writeln('--- Micro-benchmarks ---');
  stdout.writeln(
    'Pure Dart PNG->PNG (avg): ${(micro['pureDartPngMs'] as num).toStringAsFixed(1)} ms',
  );
  stdout.writeln(
    'Rust FFI PNG->PNG  (avg): ${(micro['rustPngMs'] as num).toStringAsFixed(1)} ms'
    ' (${(micro['speedupVsDart'] as num).toStringAsFixed(2)}x faster)',
  );
  stdout.writeln(
    'TransferableTypedData RT: ${(micro['transferableMs'] as num).toStringAsFixed(2)} ms',
  );
  stdout.writeln(
    '6x parallel WebP: Isolate.run=${(micro['isolateRun6xMs'] as num).toStringAsFixed(1)} ms'
    ' vs WorkerRuntime(4)=${(micro['workerPool4_6xMs'] as num).toStringAsFixed(1)} ms',
  );
  stdout.writeln();

  stdout.writeln(
      '--- HTTP End-to-End (file-based routes + OffloadedImageProcessor) ---');
  stdout.writeln(
    '${'Mode'.padRight(12)} | ${'img/s'.padLeft(7)} | ${'p50 (ms)'.padLeft(9)} | '
    '${'p95 (ms)'.padLeft(9)} | ${'hz p95'.padLeft(8)} | ${'hz max'.padLeft(8)} | '
    '${'RSS MiB'.padLeft(8)}',
  );
  stdout.writeln('-' * 78);
  for (final m in modes) {
    final workers = m['workers'] as int;
    final label = workers == 0 ? 'workers=0' : 'workers=$workers';
    stdout.writeln(
      '${label.padRight(12)} | '
      '${(m['throughput'] as num).toStringAsFixed(1).padLeft(7)} | '
      '${(m['resizeP50Ms'] as num).toStringAsFixed(1).padLeft(9)} | '
      '${(m['resizeP95Ms'] as num).toStringAsFixed(1).padLeft(9)} | '
      '${(m['healthzP95Ms'] as num).toStringAsFixed(1).padLeft(8)} | '
      '${(m['healthzMaxMs'] as num).toStringAsFixed(1).padLeft(8)} | '
      '${(m['rssMiB'] as num).toStringAsFixed(1).padLeft(8)}',
    );
  }
}

Future<Map<String, Object?>> _runMicroBenchmarks(
  Uint8List inputPng,
  String libPath,
) async {
  final dartCfg = ImageConfig(backend: ImageBackend.dart);
  final nativeCfg = ImageConfig(
    backend: ImageBackend.native,
    libraryPath: libPath,
  );
  final pngSpec = ResizeSpec(
    width: 800,
    height: 450,
    format: ImageFormat.png,
  );
  final webpSpec = ResizeSpec(
    width: 800,
    height: 450,
    format: ImageFormat.webp,
    quality: 80,
  );

  // Pure Dart PNG -> PNG (warmup 1 + measure 3)
  computeResize(ResizeJob(bytes: inputPng, spec: pngSpec, config: dartCfg));
  final dartSw = Stopwatch()..start();
  for (var i = 0; i < 3; i++) {
    computeResize(ResizeJob(bytes: inputPng, spec: pngSpec, config: dartCfg));
  }
  dartSw.stop();
  final pureDartPngMs = dartSw.elapsedMicroseconds / 1000.0 / 3;

  // Rust FFI PNG -> PNG (warmup 2 + measure 10)
  for (var i = 0; i < 2; i++) {
    computeResize(ResizeJob(bytes: inputPng, spec: pngSpec, config: nativeCfg));
  }
  final rustSw = Stopwatch()..start();
  for (var i = 0; i < 10; i++) {
    computeResize(ResizeJob(bytes: inputPng, spec: pngSpec, config: nativeCfg));
  }
  rustSw.stop();
  final rustPngMs = rustSw.elapsedMicroseconds / 1000.0 / 10;

  // TransferableTypedData round-trip (measure 10)
  final rt = Worker(workers: 1);
  await rt.start();
  await rt.run(_echoBytes, inputPng);
  final ttdSw = Stopwatch()..start();
  for (var i = 0; i < 10; i++) {
    await rt.run(_echoBytes, inputPng);
  }
  ttdSw.stop();
  await rt.dispose();
  final transferableMs = ttdSw.elapsedMicroseconds / 1000.0 / 10;

  // 6x parallel WebP resize: Isolate.run vs Core Worker(4)
  final webpWire = ResizeJob(
    bytes: inputPng,
    spec: webpSpec,
    config: nativeCfg,
  ).toWire();

  // Warmup Isolate.run
  await Isolate.run(() => resizeTask(webpWire));
  final isoSw = Stopwatch()..start();
  await Future.wait([
    for (var i = 0; i < 6; i++) Isolate.run(() => resizeTask(webpWire)),
  ]);
  isoSw.stop();
  final isolateRun6xMs = isoSw.elapsedMicroseconds / 1000.0;

  // Core Worker(4) with warm-up
  final pool = Worker(workers: 4)
    ..onWorkerStart(initImageNativeLibrary, config: libPath);
  await pool.start();
  await Future.wait([
    for (var i = 0; i < 4; i++)
      pool.run(
        resizeTask,
        webpWire,
        name: 'image.resize',
        idempotent: true,
      ),
  ]);
  final poolSw = Stopwatch()..start();
  await Future.wait([
    for (var i = 0; i < 6; i++)
      pool.run(
        resizeTask,
        webpWire,
        name: 'image.resize',
        idempotent: true,
      ),
  ]);
  poolSw.stop();
  await pool.dispose();
  final workerPool4_6xMs = poolSw.elapsedMicroseconds / 1000.0;

  return <String, Object?>{
    'pureDartPngMs': pureDartPngMs,
    'rustPngMs': rustPngMs,
    'speedupVsDart': pureDartPngMs / rustPngMs,
    'transferableMs': transferableMs,
    'isolateRun6xMs': isolateRun6xMs,
    'workerPool4_6xMs': workerPool4_6xMs,
  };
}

Future<Map<String, Object?>> _runHttpBenchmark({
  required int workers,
  required Uint8List inputPng,
  required String libPath,
  required int totalRequests,
  required int concurrency,
}) async {
  final imagePlugin = ImagePlugin(
    maxPixels: 40 * 1000 * 1000,
    maxTargetWidth: 4096,
    maxTargetHeight: 4096,
    formats: const {ImageFormat.jpeg, ImageFormat.png, ImageFormat.webp},
    stripMetadata: true,
    backend: ImageBackend.native,
    libraryPath: libPath,
  );

  final app = SkeinApp(
    config: SkeinConfig(
      maxBodyBytes: 20 * 1024 * 1024,
      bodyReadTimeout: const Duration(seconds: 30),
      requestTimeout: const Duration(seconds: 30),
      workers: workers,
    ),
  )..use(imagePlugin);

  if (workers > 0) {
    app.worker.onWorkerStart(initImageNativeLibrary, config: libPath);
  }

  await app.initialize();

  final processor = OffloadedImageProcessor(
    worker: app.worker,
    config: app.container.get<ImageConfig>(),
    maxBytes: 20 * 1024 * 1024,
  );
  app.container.registerSingleton<ImageProcessor>(processor);
  app.container.registerSingleton<ResizeImageUseCase>(
    ResizeImageUseCase(processor),
  );
  registerGeneratedRoutes(app);
  app.router.get('/healthz', (req) async {
    return SkeinResponse.json(const {'status': 'ok'});
  });

  final server = await app.start(port: 0);
  final client = HttpClient()..maxConnectionsPerHost = concurrency + 4;
  final resizeUri = Uri.parse(
    'http://127.0.0.1:${server.port}/images/resize?w=800&h=450&format=webp&q=80',
  );
  final healthUri = Uri.parse('http://127.0.0.1:${server.port}/healthz');

  try {
    // Warm up JIT + workers before measuring.
    final warmCount = workers > 0 ? workers * 2 : 2;
    await Future.wait([
      for (var i = 0; i < warmCount; i++)
        _postResize(client, resizeUri, inputPng),
    ]);

    final resizeLatenciesMs = <double>[];
    final healthLatenciesMs = <double>[];
    var stopHealth = false;

    final healthLoop = () async {
      while (!stopHealth) {
        final sw = Stopwatch()..start();
        final req = await client.getUrl(healthUri);
        final res = await req.close();
        await res.drain<void>();
        sw.stop();
        healthLatenciesMs.add(sw.elapsedMicroseconds / 1000.0);
        await Future<void>.delayed(const Duration(milliseconds: 15));
      }
    }();

    var nextIdx = 0;
    final totalSw = Stopwatch()..start();
    await Future.wait([
      for (var c = 0; c < concurrency; c++)
        () async {
          while (true) {
            final idx = nextIdx++;
            if (idx >= totalRequests) {
              break;
            }
            final elapsed = await _postResize(client, resizeUri, inputPng);
            resizeLatenciesMs.add(elapsed);
          }
        }(),
    ]);
    totalSw.stop();
    stopHealth = true;
    await healthLoop;

    resizeLatenciesMs.sort();
    healthLatenciesMs.sort();
    final totalSeconds = totalSw.elapsedMicroseconds / 1e6;
    final throughput = totalRequests / totalSeconds;
    final rssMiB = ProcessInfo.currentRss / (1024 * 1024);

    return <String, Object?>{
      'workers': workers,
      'totalRequests': totalRequests,
      'concurrency': concurrency,
      'totalMs': totalSw.elapsedMicroseconds / 1000.0,
      'throughput': throughput,
      'resizeP50Ms': _percentile(resizeLatenciesMs, 0.50),
      'resizeP95Ms': _percentile(resizeLatenciesMs, 0.95),
      'resizeP99Ms': _percentile(resizeLatenciesMs, 0.99),
      'healthzCount': healthLatenciesMs.length,
      'healthzP50Ms': _percentile(healthLatenciesMs, 0.50),
      'healthzP95Ms': _percentile(healthLatenciesMs, 0.95),
      'healthzMaxMs': healthLatenciesMs.isEmpty ? 0.0 : healthLatenciesMs.last,
      'rssMiB': rssMiB,
    };
  } finally {
    client.close(force: true);
    await app.close();
  }
}

Future<double> _postResize(
  HttpClient client,
  Uri uri,
  Uint8List body,
) async {
  final sw = Stopwatch()..start();
  final req = await client.postUrl(uri);
  req.headers.contentType = ContentType('image', 'png');
  req.contentLength = body.length;
  req.add(body);
  final res = await req.close();
  final out = await res.fold<int>(0, (sum, chunk) => sum + chunk.length);
  sw.stop();
  if (res.statusCode != 200 || out == 0) {
    throw StateError(
        'Unexpected resize response: status=${res.statusCode}, bytes=$out');
  }
  return sw.elapsedMicroseconds / 1000.0;
}

Uint8List _echoBytes(Uint8List data) => data;

double _percentile(List<double> sorted, double p) {
  if (sorted.isEmpty) {
    return 0.0;
  }
  final idx = ((sorted.length - 1) * p).round().clamp(0, sorted.length - 1);
  return sorted[idx];
}

/// Generates a deterministic synthetic `1920x1080` RGBA PNG whose compressed
/// size closely matches the ~916 KiB baseline workload.
Uint8List _generateSyntheticPng({required int width, required int height}) {
  final rowBytes = width * 4 + 1;
  final raw = Uint8List(rowBytes * height);
  for (var y = 0; y < height; y++) {
    final rowStart = y * rowBytes;
    raw[rowStart] = 0; // filter byte: None
    final gy = (y * 255) ~/ height;
    for (var x = 0; x < width; x++) {
      final p = rowStart + 1 + x * 4;
      final gx = (x * 255) ~/ width;
      raw[p] = (gx & 0xF8);
      raw[p + 1] = (gy & 0xF8);
      raw[p + 2] = (((x ^ y) & 0x1F) << 3);
      raw[p + 3] = 255;
    }
  }

  final compressed = zlib.encode(raw);
  final out = BytesBuilder(copy: false)
    ..add(const <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);

  final ihdr = ByteData(13)
    ..setUint32(0, width)
    ..setUint32(4, height)
    ..setUint8(8, 8) // bit depth
    ..setUint8(9, 6) // color type: RGBA
    ..setUint8(10, 0)
    ..setUint8(11, 0)
    ..setUint8(12, 0);
  _writeChunk(out, 'IHDR', ihdr.buffer.asUint8List());
  _writeChunk(out, 'IDAT', compressed);
  _writeChunk(out, 'IEND', const <int>[]);
  return out.toBytes();
}

void _writeChunk(BytesBuilder out, String type, List<int> data) {
  final lenBuf = ByteData(4)..setUint32(0, data.length);
  out.add(lenBuf.buffer.asUint8List());
  final typeBytes = ascii.encode(type);
  out.add(typeBytes);
  out.add(data);
  final crc = _crc32(typeBytes, data);
  final crcBuf = ByteData(4)..setUint32(0, crc);
  out.add(crcBuf.buffer.asUint8List());
}

int _crc32(List<int> type, List<int> data) {
  var crc = 0xFFFFFFFF;
  for (final b in type) {
    crc = _crcTable[(crc ^ b) & 0xFF] ^ (crc >> 8);
  }
  for (final b in data) {
    crc = _crcTable[(crc ^ b) & 0xFF] ^ (crc >> 8);
  }
  return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

final List<int> _crcTable = List<int>.generate(256, (n) {
  var c = n;
  for (var k = 0; k < 8; k++) {
    c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
  }
  return c;
});
