import 'dart:typed_data';

import 'package:skein_image/tasks.dart';

import 'config.dart';
import 'format.dart';
import 'processor.dart';
import 'wire.dart';

/// In-isolate [ImageProcessor] implementation (`PL-2`).
///
/// Runs [resizeTask] / [inspectTask] directly on the current isolate through
/// the exact same versioned wire contract used when a host project wraps those
/// tasks with `workers.run`.
class LocalImageProcessor implements ImageProcessor {
  /// Creates a [LocalImageProcessor] with optional [config].
  LocalImageProcessor([ImageConfig? config]) : config = config ?? ImageConfig();

  /// Domain configuration.
  final ImageConfig config;

  @override
  Future<ResizedImage> resize(Uint8List bytes, ResizeSpec spec) async {
    final wire = resizeTask(
      ResizeJob(bytes: bytes, spec: spec, config: config).toWire(),
    );
    return ResizedImage.fromWire(wire);
  }

  @override
  Future<ImageInfo> inspect(Uint8List bytes) async {
    final wire = inspectTask(
      InspectJob(bytes: bytes, config: config).toWire(),
    );
    return imageInfoFromWire(wire);
  }
}
