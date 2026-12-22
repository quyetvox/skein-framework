import 'dart:convert';
import 'dart:io';

import 'package:skein/skein.dart';
import 'package:skein_hash/skein_hash.dart';
import 'package:skein_image/skein_image.dart';
import 'package:skein_image/tasks.dart';

/// Builds a SkeinApp configured with TWO CPU-heavy plugins (`skein_image` +
/// `skein_hash`) sharing a single Core [Worker] pool (`SkeinConfig.workers`).
///
/// Notice: zero `WorkerPlugin`, zero `skein_worker` dependency, and routes
/// simply call `await req.worker.run(...)`.
SkeinApp buildMediaPipelineApp({
  int workers = 2,
  int maxBodyBytes = 10 * 1024 * 1024,
  String nativeDir = 'native',
  ImageBackend imageBackend = ImageBackend.auto,
  int defaultHashIterations = 10000,
}) {
  final imagePlugin = ImagePlugin(
    backend: imageBackend,
    maxPixels: 40 * 1000 * 1000,
    maxTargetWidth: 4096,
    maxTargetHeight: 4096,
    formats: const {
      ImageFormat.jpeg,
      ImageFormat.png,
      ImageFormat.webp,
    },
    stripMetadata: true,
  );

  final hashPlugin = HashPlugin(
    defaultIterations: defaultHashIterations,
    maxIterations: 200000,
    maxInputBytes: maxBodyBytes,
  );

  final app = SkeinApp(
    config: SkeinConfig(
      workers: workers,
      nativeDir: nativeDir,
      maxBodyBytes: maxBodyBytes,
      bodyReadTimeout: const Duration(seconds: 30),
      requestTimeout: const Duration(seconds: 30),
    ),
  )
    ..use(imagePlugin)
    ..use(hashPlugin);

  app.enableHealthEndpoints();

  app.router.get('/', (req) {
    return SkeinResponse.json(const {
      'service': 'skein-media-pipeline-example',
      'plugins': ['skein_image', 'skein_hash'],
      'endpoints': [
        'POST /pipeline/process?w=8&h=8&format=png',
        'POST /crypto/hash',
        'GET /metrics/worker',
        'GET /healthz',
        'GET /readyz',
      ],
    });
  });

  app.router.get('/metrics/worker', (req) {
    return SkeinResponse.json(req.worker.metrics.toJson());
  });

  // Runs BOTH heavy plugins in parallel on the single shared Core Worker pool!
  app.router.post('/pipeline/process', (req) async {
    final imageConfig = req.container.get<ImageConfig>();
    final hashConfig = req.container.get<HashConfig>();
    final rawBytes = await req.readBytes();
    if (rawBytes.isEmpty) {
      throw const BadRequestException('Image body must not be empty.');
    }

    final width = int.tryParse(req.query['w'] ?? '8') ?? 8;
    final height = int.tryParse(req.query['h'] ?? '8') ?? 8;
    final format = _parseFormat(req.query['format'] ?? 'png');
    final passphrase = req.headers.value('x-passphrase')?.trim();

    final resizeFuture = req.worker.run(
      resizeTask,
      ResizeJob(
        bytes: rawBytes,
        spec: ResizeSpec(width: width, height: height, format: format),
        config: imageConfig,
      ).toWire(),
      name: 'image.resize',
      idempotent: true,
    );

    final digestFuture = req.worker.run(
      sha256DigestTask,
      Sha256Job(bytes: rawBytes, config: hashConfig).toWire(),
      name: 'hash.sha256',
      idempotent: true,
    );

    final passphraseFuture = (passphrase != null && passphrase.isNotEmpty)
        ? req.worker.run(
            pbkdf2HashTask,
            Pbkdf2Job(
              password: passphrase,
              salt: req.requestId,
              config: hashConfig,
            ).toWire(),
            name: 'hash.pbkdf2',
            idempotent: true,
          )
        : null;

    final resizeWire = await resizeFuture;
    final digestWire = await digestFuture;
    final passphraseWire =
        passphraseFuture != null ? await passphraseFuture : null;

    final resized = ResizedImage.fromWire(resizeWire);
    final DigestResult digest;
    final DigestResult? passphraseDigest;
    try {
      digest = DigestResult.fromWire(digestWire);
      passphraseDigest =
          passphraseWire != null ? DigestResult.fromWire(passphraseWire) : null;
    } on HashError catch (error) {
      throw BadRequestException(error.message);
    }

    return SkeinResponse.json(<String, Object?>{
      'image': <String, Object?>{
        'width': resized.width,
        'height': resized.height,
        'format': resized.format.name,
        'outputBytes': resized.bytes.length,
        'base64': base64Encode(resized.bytes),
      },
      'fingerprint': digest.hex,
      if (passphraseDigest != null) 'passphraseHash': passphraseDigest.hex,
      'workers': req.worker.workers,
    });
  });

  app.router.post('/crypto/hash', (req) async {
    final hashConfig = req.container.get<HashConfig>();
    final body = await req.readJson() as Map<String, Object?>;
    final password = body['password'] as String? ?? '';
    final salt = body['salt'] as String? ?? 'skein-default-salt';
    final iterations =
        body['iterations'] as int? ?? hashConfig.defaultIterations;

    final wire = await req.worker.run(
      pbkdf2HashTask,
      Pbkdf2Job(
        password: password,
        salt: salt,
        iterations: iterations,
        config: hashConfig,
      ).toWire(),
      name: 'hash.pbkdf2',
      idempotent: true,
    );

    final DigestResult result;
    try {
      result = DigestResult.fromWire(wire);
    } on HashError catch (error) {
      throw UnprocessableEntityException(error.message);
    }
    return SkeinResponse.json(result.toJson());
  });

  return app;
}

ImageFormat _parseFormat(String raw) {
  return switch (raw.toLowerCase()) {
    'jpeg' || 'jpg' => ImageFormat.jpeg,
    'webp' => ImageFormat.webp,
    'png' => ImageFormat.png,
    _ => throw UnsupportedMediaTypeException('Unsupported format: $raw'),
  };
}

Future<void> main() async {
  final port = int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080;
  final workers =
      int.tryParse(Platform.environment['SKEIN_WORKERS'] ?? '') ?? 2;
  final nativeDir = Platform.environment['SKEIN_NATIVE_DIR'] ?? 'native';

  final app = buildMediaPipelineApp(
    workers: workers,
    nativeDir: nativeDir,
  );
  final server = await app.start(port: port);
  app.listenForShutdownSignals();
  stdout.writeln(
    'skein media_pipeline listening on http://127.0.0.1:${server.port} '
    '(workers: $workers, nativeDir: $nativeDir)',
  );
}
