import 'dart:typed_data';

import 'package:skein/skein.dart';
import 'package:skein_image/skein_image.dart';
import 'package:skein_image/tasks.dart';

import '../application/errors.dart';

/// Host-project infrastructure adapter that wraps pure `skein_image` tasks
/// with Core [Worker.run].
///
/// This is the single place that decides offload policy, translates
/// `Worker*` and `ImageError` into application errors, and enforces the host's
/// pre-queue byte limit.
class OffloadedImageProcessor implements ImageProcessor {
  OffloadedImageProcessor({
    required Worker worker,
    required ImageConfig config,
    this.maxBytes = 20 * 1024 * 1024,
  })  : _worker = worker,
        _config = config;

  final Worker _worker;
  final ImageConfig _config;
  final int maxBytes;

  @override
  Future<ResizedImage> resize(Uint8List bytes, ResizeSpec spec) async {
    _checkMaxBytes(bytes);
    try {
      final wire = await _worker.run(
        resizeTask,
        ResizeJob(bytes: bytes, spec: spec, config: _config).toWire(),
        name: 'image.resize',
        timeout: const Duration(seconds: 15),
        idempotent: true,
      );
      return ResizedImage.fromWire(wire);
    } on ImageError catch (e) {
      throw _mapImageError(e);
    } on WorkerException catch (e) {
      throw _mapWorkerError(e);
    }
  }

  @override
  Future<ImageInfo> inspect(Uint8List bytes) async {
    _checkMaxBytes(bytes);
    try {
      final wire = await _worker.run(
        inspectTask,
        InspectJob(bytes: bytes, config: _config).toWire(),
        name: 'image.inspect',
        timeout: const Duration(seconds: 5),
        idempotent: true,
      );
      return imageInfoFromWire(wire);
    } on ImageError catch (e) {
      throw _mapImageError(e);
    } on WorkerException catch (e) {
      throw _mapWorkerError(e);
    }
  }

  void _checkMaxBytes(Uint8List bytes) {
    if (bytes.length > maxBytes) {
      throw const AppPayloadTooLarge();
    }
  }

  AppError _mapImageError(ImageError error) {
    return switch (error) {
      UnsupportedImageFormat() => AppUnsupportedFormat(error.message),
      ImageLimitExceeded() => AppInvalidImage(error.message),
      InvalidImageInput() => AppInvalidImage(error.message),
      ImageInternalError() => AppInternalError(error.message),
    };
  }

  AppError _mapWorkerError(WorkerException error) {
    return switch (error) {
      WorkerOverloaded() => AppOverloaded(error.message),
      WorkerShutdown() => AppOverloaded(error.message),
      WorkerTimeout() => AppTimeout(error.message),
      WorkerCrashed() => AppInternalError(error.message),
      TaskFailed() => AppInternalError(error.message),
    };
  }
}
