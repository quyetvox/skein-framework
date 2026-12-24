/// Execution backend used by [ImagePlugin] and isolate image tasks.
enum ImageBackend {
  /// Use the Rust native library when available, falling back to pure Dart
  /// when the native binary is absent on the current platform.
  auto('auto'),

  /// Require the Rust native FFI library (throws if unavailable).
  native('native'),

  /// Force the pure-Dart fallback implementation (useful for benchmarking and
  /// platforms without a compiled native library).
  dart('dart');

  const ImageBackend(this.wireName);

  /// `SendPort`-safe string representation.
  final String wireName;

  /// Resolves an [ImageBackend] from its wire name.
  static ImageBackend fromWireName(String? value) {
    return switch (value) {
      'native' => ImageBackend.native,
      'dart' => ImageBackend.dart,
      _ => ImageBackend.auto,
    };
  }
}

/// Supported image formats for [ImagePlugin].
enum ImageFormat {
  /// JPEG (`image/jpeg`).
  jpeg(1, 'image/jpeg', 'jpeg'),

  /// PNG (`image/png`).
  png(2, 'image/png', 'png'),

  /// WebP (`image/webp`).
  webp(4, 'image/webp', 'webp'),

  /// GIF (`image/gif`).
  gif(8, 'image/gif', 'gif'),

  /// BMP (`image/bmp`).
  bmp(16, 'image/bmp', 'bmp'),

  /// TIFF (`image/tiff`).
  tiff(32, 'image/tiff', 'tiff');

  const ImageFormat(this.bit, this.mimeType, this.shortName);

  /// Bitmask value matching the Rust native ABI.
  final int bit;

  /// Standard HTTP `Content-Type` for this format.
  final String mimeType;

  /// Short lowercase format name (e.g. `'webp'`).
  final String shortName;

  /// Combines a set of [formats] into an ABI bitmask.
  static int bitmaskOf(Set<ImageFormat> formats) {
    var mask = 0;
    for (final format in formats) {
      mask |= format.bit;
    }
    return mask;
  }

  /// Resolves an [ImageFormat] from its ABI [bit].
  static ImageFormat fromBit(int bit) {
    return switch (bit) {
      1 => ImageFormat.jpeg,
      2 => ImageFormat.png,
      4 => ImageFormat.webp,
      8 => ImageFormat.gif,
      16 => ImageFormat.bmp,
      32 => ImageFormat.tiff,
      _ => throw ArgumentError.value(bit, 'bit', 'Unknown image format bit.'),
    };
  }
}

/// How an image is fitted when both `width` and `height` are specified.
enum ImageFit {
  /// Fills the target `width` x `height` box while preserving aspect ratio by
  /// center-cropping excess edges (ideal for avatars and thumbnails).
  cover(0),

  /// Scales to fit completely inside `width` x `height` while preserving aspect
  /// ratio (output may be smaller than the bounding box on one axis).
  contain(1),

  /// Stretches or squashes to exact `width` x `height`, ignoring aspect ratio.
  fill(2);

  const ImageFit(this.code);

  /// Integer code matching the Rust native ABI.
  final int code;

  /// Resolves an [ImageFit] from its ABI [code].
  static ImageFit fromCode(int code) {
    return switch (code) {
      0 => ImageFit.cover,
      1 => ImageFit.contain,
      2 => ImageFit.fill,
      _ => throw ArgumentError.value(code, 'code', 'Unknown image fit code.'),
    };
  }
}

/// Resampling filter used by the SIMD-accelerated Rust resizer.
enum ResizeFilter {
  /// Bicubic Catmull-Rom convolution — balanced speed and sharpness (default).
  catmullRom(0),

  /// Lanczos3 convolution — highest sharpness for photography downscaling.
  lanczos3(1),

  /// Bilinear convolution — very fast, smooth previews/thumbnails.
  bilinear(2),

  /// Nearest-neighbor — fastest, suitable for pixel art.
  nearest(3);

  const ResizeFilter(this.code);

  /// Integer code matching the Rust native ABI.
  final int code;

  /// Resolves a [ResizeFilter] from its ABI [code].
  static ResizeFilter fromCode(int code) {
    return switch (code) {
      0 => ResizeFilter.catmullRom,
      1 => ResizeFilter.lanczos3,
      2 => ResizeFilter.bilinear,
      3 => ResizeFilter.nearest,
      _ => throw ArgumentError.value(code, 'code', 'Unknown filter code.'),
    };
  }
}

/// Clockwise 90-degree rotation steps applied before resizing.
enum ImageRotation {
  /// No rotation (0 degrees).
  none(0),

  /// Rotate 90 degrees clockwise.
  cw90(90),

  /// Rotate 180 degrees.
  cw180(180),

  /// Rotate 270 degrees clockwise (90 degrees counter-clockwise).
  cw270(270);

  const ImageRotation(this.degrees);

  /// Clockwise rotation angle in degrees.
  final int degrees;

  /// Resolves an [ImageRotation] from [degrees].
  static ImageRotation fromDegrees(int degrees) {
    return switch (degrees) {
      0 => ImageRotation.none,
      90 => ImageRotation.cw90,
      180 => ImageRotation.cw180,
      270 => ImageRotation.cw270,
      _ => throw ArgumentError.value(
          degrees,
          'degrees',
          'Must be 0, 90, 180, or 270.',
        ),
    };
  }
}

/// Header-only metadata returned by [ImagePlugin.inspect] or
/// [NativeImageLibrary.inspectBytes].
class ImageInfo {
  /// Creates an [ImageInfo].
  const ImageInfo({
    required this.width,
    required this.height,
    required this.format,
    required this.bytes,
  });

  /// Image width in pixels.
  final int width;

  /// Image height in pixels.
  final int height;

  /// Detected image format (from content magic bytes).
  final ImageFormat format;

  /// Input payload size in bytes.
  final int bytes;

  /// Serializes this metadata to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
        'width': width,
        'height': height,
        'format': format.shortName,
        'mimeType': format.mimeType,
        'bytes': bytes,
      };
}
