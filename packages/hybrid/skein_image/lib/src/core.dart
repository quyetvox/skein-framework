import 'package:skein/skein.dart';

import 'errors.dart';
import 'ffi_bindings.dart';
import 'format.dart';
import 'pure_dart_backend.dart';
import 'wire.dart';

// Isolate-local native library handle (lazy & idempotent per isolate, PL-6).
NativeImageLibrary? _isolateNativeLib;
const PureDartImageBackend _pureDart = PureDartImageBackend();

/// Optional warm-up initializer that opens the Rust dynamic library once per
/// isolate and verifies ABI compatibility (`skein_image_abi_version()`).
///
/// The plugin itself initializes lazily inside [computeResize] /
/// [computeInspect] (`PL-6`). Host projects may optionally pass this function
/// to `app.worker.onWorkerStart` to warm up workers before `/readyz`.
void initImageNativeLibrary(Object? libraryPath) {
  _isolateNativeLib ??= NativeImageLibrary.open(
    libraryPath: libraryPath as String?,
  );
}

/// Pure core resize computation (`PL-2`, `PL-5`, `PL-6`, `PL-7`).
ResizedImage computeResize(ResizeJob job) {
  final cfg = job.config;
  final spec = job.spec;
  final lib = _resolveNativeLib(cfg.backend, cfg.libraryPath);
  final effectiveStrip = spec.stripMetadata ?? cfg.stripMetadata;
  final allowedMask = ImageFormat.bitmaskOf(cfg.formats);

  try {
    final res = lib != null
        ? lib.resizeBytes(
            job.bytes,
            targetWidth: spec.width,
            targetHeight: spec.height,
            maxTargetWidth: cfg.maxTargetWidth,
            maxTargetHeight: cfg.maxTargetHeight,
            maxPixels: cfg.maxPixels,
            allowedInputFormats: allowedMask,
            outputFormat: spec.format,
            quality: spec.quality,
            fit: spec.fit,
            filter: spec.filter,
            withoutEnlargement: spec.withoutEnlargement,
            rotate: spec.rotate,
            flipHorizontal: spec.flipHorizontal,
            flipVertical: spec.flipVertical,
            grayscale: spec.grayscale,
            allowKeepDimensions: spec.allowKeepDimensions,
            stripMetadata: effectiveStrip,
            blurSigma: spec.blurSigma,
          )
        : _pureDart.resizeBytes(
            job.bytes,
            targetWidth: spec.width,
            targetHeight: spec.height,
            maxTargetWidth: cfg.maxTargetWidth,
            maxTargetHeight: cfg.maxTargetHeight,
            maxPixels: cfg.maxPixels,
            allowedInputFormats: allowedMask,
            outputFormat: spec.format,
            quality: spec.quality,
            fit: spec.fit,
            filter: spec.filter,
            withoutEnlargement: spec.withoutEnlargement,
            rotate: spec.rotate,
            flipHorizontal: spec.flipHorizontal,
            flipVertical: spec.flipVertical,
            grayscale: spec.grayscale,
            allowKeepDimensions: spec.allowKeepDimensions,
            stripMetadata: effectiveStrip,
            blurSigma: spec.blurSigma,
          );
    return ResizedImage(
      bytes: res.bytes,
      width: res.width,
      height: res.height,
      format: res.format,
    );
  } catch (error) {
    throw _mapBackendError(error);
  }
}

/// Pure core header-only image inspection (`PL-2`, `PL-5`, `PL-6`).
ImageInfo computeInspect(InspectJob job) {
  final cfg = job.config;
  final lib = _resolveNativeLib(cfg.backend, cfg.libraryPath);
  final allowedMask = ImageFormat.bitmaskOf(cfg.formats);

  try {
    return lib != null
        ? lib.inspectBytes(
            job.bytes,
            allowedInputFormats: allowedMask,
            maxPixels: cfg.maxPixels,
          )
        : _pureDart.inspectBytes(
            job.bytes,
            allowedInputFormats: allowedMask,
            maxPixels: cfg.maxPixels,
          );
  } catch (error) {
    throw _mapBackendError(error);
  }
}

NativeImageLibrary? _resolveNativeLib(
  ImageBackend backend,
  String? libraryPath,
) {
  if (backend == ImageBackend.dart) {
    return null;
  }
  final cached = _isolateNativeLib;
  if (cached != null) {
    return cached;
  }
  if (backend == ImageBackend.native) {
    return _isolateNativeLib = NativeImageLibrary.open(
      libraryPath: libraryPath,
    );
  }
  return _isolateNativeLib = NativeImageLibrary.tryOpen(
    libraryPath: libraryPath,
  );
}

ImageError _mapBackendError(Object error) {
  if (error is ImageError) {
    return error;
  }
  if (error is UnsupportedMediaTypeException) {
    return UnsupportedImageFormat(error.detail ?? error.title);
  }
  if (error is PayloadTooLargeException) {
    return ImageLimitExceeded(error.detail ?? error.title);
  }
  if (error is UnprocessableEntityException) {
    return InvalidImageInput(error.detail ?? error.title);
  }
  if (error is HttpException) {
    if (error.statusCode == 415) {
      return UnsupportedImageFormat(error.detail ?? error.title);
    }
    if (error.statusCode == 422 || error.statusCode == 400) {
      return InvalidImageInput(error.detail ?? error.title);
    }
    return ImageInternalError(error.detail ?? error.title);
  }
  if (error is ArgumentError) {
    return InvalidImageInput(error.message?.toString() ?? error.toString());
  }
  return ImageInternalError(error.toString());
}
