import 'dart:typed_data';

import 'format.dart';
import 'wire.dart';

/// Application-layer port for image processing (`PL-2`).
///
/// Use cases depend on [ImageProcessor] rather than concrete isolate pools,
/// [ImagePlugin], or FFI bindings.
abstract interface class ImageProcessor {
  /// Resizes, transforms, and encodes [bytes] according to [spec].
  Future<ResizedImage> resize(Uint8List bytes, ResizeSpec spec);

  /// Inspects image headers without full pixel decoding.
  Future<ImageInfo> inspect(Uint8List bytes);
}
