/// Public top-level, pure task entrypoints for `skein_image` (`PL-3`).
///
/// These functions accept and return versioned wire maps containing only plain
/// Dart primitives and `Uint8List`. They have zero dependency on `dart:isolate`,
/// `Worker.run`, DI, or HTTP types, and return domain errors as wire data
/// (`PL-8`).
library;

import 'src/core.dart';
import 'src/errors.dart';
import 'src/wire.dart';

export 'src/core.dart' show initImageNativeLibrary;
export 'src/wire.dart'
    show
        imageInfoFromWire,
        imageInfoToWire,
        imageWireVersion,
        InspectJob,
        ResizeJob;

/// Pure top-level task that decodes, resizes, transforms, and encodes an image.
///
/// Business errors are returned as wire data:
/// `{'v': imageWireVersion, 'error': e.code, 'message': e.message}`.
Map<String, Object?> resizeTask(Map<String, Object?> wire) {
  try {
    final job = ResizeJob.fromWire(wire);
    return computeResize(job).toWire();
  } on ImageError catch (e) {
    return <String, Object?>{
      'v': imageWireVersion,
      'error': e.code,
      'message': e.message,
    };
  }
}

/// Pure top-level task that inspects image headers without full pixel decoding.
///
/// Business errors are returned as wire data:
/// `{'v': imageWireVersion, 'error': e.code, 'message': e.message}`.
Map<String, Object?> inspectTask(Map<String, Object?> wire) {
  try {
    final job = InspectJob.fromWire(wire);
    return imageInfoToWire(computeInspect(job));
  } on ImageError catch (e) {
    return <String, Object?>{
      'v': imageWireVersion,
      'error': e.code,
      'message': e.message,
    };
  }
}
