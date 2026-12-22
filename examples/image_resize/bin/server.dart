import 'dart:io';

import 'package:skein/skein.dart';
import 'package:skein_image/skein_image.dart';
import 'package:skein_image/tasks.dart';

import 'package:image_resize_example/application/resize_use_case.dart';
import 'routes.g.dart';
import 'package:image_resize_example/infrastructure/offloaded_image_processor.dart';

Future<void> main() async {
  final port = int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080;
  final workersCount =
      int.tryParse(Platform.environment['SKEIN_WORKERS'] ?? '') ?? 2;
  final maxBodyBytes = int.tryParse(
        Platform.environment['SKEIN_IMAGE_MAX_BYTES'] ?? '',
      ) ??
      20 * 1024 * 1024;

  // 1. Host configures workers (> 0 => pool, 0 => inline) and centralized
  //    prebuilt nativeDir right in SkeinConfig. Zero extra plugin boilerplate!
  final imagePlugin = ImagePlugin(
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

  final app = SkeinApp(
    config: SkeinConfig(
      maxBodyBytes: maxBodyBytes,
      bodyReadTimeout: const Duration(seconds: 30),
      requestTimeout: const Duration(seconds: 30),
      workers: workersCount,
      nativeDir: 'native',
    ),
  )..use(imagePlugin);

  // Optional warm-up hook so workers pre-load the Rust cdylib before /readyz.
  if (imagePlugin.config.backend != ImageBackend.dart) {
    final libPath = imagePlugin.config.backend == ImageBackend.native
        ? NativeImageLibrary.resolveLibraryPath(
            explicitPath: imagePlugin.config.libraryPath,
            nativeDir: app.config.nativeDir,
          )
        : NativeImageLibrary.tryResolveLibraryPath(
            explicitPath: imagePlugin.config.libraryPath,
            nativeDir: app.config.nativeDir,
          );
    if (libPath != null && app.worker.workers > 0) {
      app.worker.onWorkerStart(initImageNativeLibrary, config: libPath);
    }
  }

  // 2. Initialize plugins and start worker pool eagerly.
  await app.initialize();

  // 3. Composition root: wrap skein_image tasks with Core app.worker.run().
  final processor = OffloadedImageProcessor(
    worker: app.worker,
    config: app.container.get<ImageConfig>(),
    maxBytes: maxBodyBytes,
  );
  app.container.registerSingleton<ImageProcessor>(processor);
  app.container.registerSingleton<ResizeImageUseCase>(
    ResizeImageUseCase(processor),
  );

  // 4. Mount Dart Frog-style generated routes from routes/.
  registerGeneratedRoutes(app);

  // 5. Health & readiness endpoints.
  app.router.get('/healthz', (req) async {
    return SkeinResponse.json(const {'status': 'ok'});
  });
  app.router.get('/readyz', (req) async {
    final report = await app.health.checkReadiness(req.cancellationToken);
    return SkeinResponse.json(
      report.toJson(),
      statusCode: report.healthy ? 200 : 503,
    );
  });

  final server = await app.start(port: port);
  app.listenForShutdownSignals();
  stdout.writeln(
    'skein image_resize listening on http://127.0.0.1:${server.port} '
    '(workers: $workersCount)',
  );
}
