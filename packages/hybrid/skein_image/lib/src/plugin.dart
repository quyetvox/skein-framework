import 'package:skein/skein.dart';

import 'config.dart';
import 'ffi_bindings.dart';
import 'format.dart';

/// Pure Skein plugin for Rust-backed image processing (`PL-1`..`PL-10`).
///
/// [ImagePlugin] has **zero** awareness of `dart:isolate`, `Worker.run`, or
/// HTTP routes. It only registers [ImageConfig] into the app's DI container,
/// and during [boot] resolves any prebuilt native library under
/// `app.config.nativeDir` when `libraryPath` was not set explicitly.
///
/// Host projects decide whether to call `req.worker.run(resizeTask, ...)`
/// directly or bind `ImageProcessor` to `LocalImageProcessor` / an offloaded
/// adapter wrapping `resizeTask` / `inspectTask` from
/// `package:skein_image/tasks.dart`.
class ImagePlugin extends SkeinModule {
  /// Creates an [ImagePlugin] with domain configuration.
  ImagePlugin({
    int maxPixels = 40 * 1000 * 1000,
    int maxTargetWidth = 4096,
    int maxTargetHeight = 4096,
    Set<ImageFormat> formats = const {
      ImageFormat.jpeg,
      ImageFormat.png,
      ImageFormat.webp,
    },
    bool stripMetadata = true,
    ImageBackend backend = ImageBackend.auto,
    String? libraryPath,
    ImageConfig? config,
  }) : config = config ??
            ImageConfig(
              maxPixels: maxPixels,
              maxTargetWidth: maxTargetWidth,
              maxTargetHeight: maxTargetHeight,
              formats: formats,
              stripMetadata: stripMetadata,
              backend: backend,
              libraryPath: libraryPath,
            );

  /// Image domain configuration registered into the app's DI container.
  final ImageConfig config;

  @override
  String get name => 'image';

  @override
  void register(Container container) {
    container.registerSingleton<ImageConfig>(config);
  }

  @override
  void boot(SkeinApp app) {
    if (config.libraryPath == null && config.backend != ImageBackend.dart) {
      final resolved = NativeImageLibrary.tryResolveLibraryPath(
        nativeDir: app.config.nativeDir,
      );
      if (resolved != null) {
        app.container.registerSingleton<ImageConfig>(
          config.copyWith(libraryPath: resolved),
        );
      }
    }
  }
}
