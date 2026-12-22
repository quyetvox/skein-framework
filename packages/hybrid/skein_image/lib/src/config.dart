import 'format.dart';

/// Pure domain configuration for `skein_image` (`PL-1`, `PL-9`).
///
/// Contains only image-processing rules and content limits — never worker pool
/// size, queue limits, timeouts, or offload mode flags.
class ImageConfig {
  /// Creates an [ImageConfig].
  ImageConfig({
    this.maxPixels = 40 * 1000 * 1000,
    this.maxTargetWidth = 4096,
    this.maxTargetHeight = 4096,
    this.formats = const {
      ImageFormat.jpeg,
      ImageFormat.png,
      ImageFormat.webp,
    },
    this.stripMetadata = true,
    this.backend = ImageBackend.auto,
    this.libraryPath,
  }) {
    if (maxPixels <= 0) {
      throw ArgumentError.value(maxPixels, 'maxPixels', 'Must be > 0.');
    }
    if (maxTargetWidth <= 0) {
      throw ArgumentError.value(
        maxTargetWidth,
        'maxTargetWidth',
        'Must be > 0.',
      );
    }
    if (maxTargetHeight <= 0) {
      throw ArgumentError.value(
        maxTargetHeight,
        'maxTargetHeight',
        'Must be > 0.',
      );
    }
    if (formats.isEmpty) {
      throw ArgumentError.value(formats, 'formats', 'Must not be empty.');
    }
  }

  /// Maximum allowed source image pixel count (`width * height`), checked from
  /// headers before full pixel decoding.
  final int maxPixels;

  /// Upper bound on resized output width.
  final int maxTargetWidth;

  /// Upper bound on resized output height.
  final int maxTargetHeight;

  /// Allowed input image formats (verified by magic bytes).
  final Set<ImageFormat> formats;

  /// Whether to strip EXIF/XMP/IPTC metadata from output images.
  final bool stripMetadata;

  /// Execution backend (`auto`, `native`, or `dart`).
  final ImageBackend backend;

  /// Optional explicit path to the compiled Rust dynamic library.
  final String? libraryPath;

  /// Returns a copy of this config with an optional updated [libraryPath].
  ImageConfig copyWith({String? libraryPath}) {
    return ImageConfig(
      maxPixels: maxPixels,
      maxTargetWidth: maxTargetWidth,
      maxTargetHeight: maxTargetHeight,
      formats: formats,
      stripMetadata: stripMetadata,
      backend: backend,
      libraryPath: libraryPath ?? this.libraryPath,
    );
  }
}
