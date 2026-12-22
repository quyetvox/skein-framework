import 'dart:typed_data';

import 'package:skein_image/skein_image.dart';

/// Pure application use cases depending only on the [ImageProcessor] port.
///
/// Knows nothing about HTTP, isolates, `Workers`, or Rust FFI (`AP-1`, `AP-6`).
class ResizeImageUseCase {
  const ResizeImageUseCase(this._images);

  final ImageProcessor _images;

  Future<ResizedImage> resize(
    Uint8List bytes, {
    required int width,
    int height = 0,
    ImageFormat format = ImageFormat.webp,
    int quality = 80,
    bool allowKeepDimensions = false,
  }) {
    return _images.resize(
      bytes,
      ResizeSpec(
        width: width,
        height: height,
        format: format,
        quality: quality,
        allowKeepDimensions: allowKeepDimensions,
      ),
    );
  }

  Future<ImageInfo> inspect(Uint8List bytes) => _images.inspect(bytes);
}
