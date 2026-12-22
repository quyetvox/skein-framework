import 'dart:typed_data';

import 'config.dart';
import 'errors.dart';
import 'format.dart';

/// Current version of the `skein_image` wire contract (`PL-4`).
const int imageWireVersion = 1;

/// Immutable specification describing how an image should be resized,
/// transformed, and encoded.
class ResizeSpec {
  /// Creates a [ResizeSpec].
  ResizeSpec({
    this.width = 0,
    this.height = 0,
    this.format = ImageFormat.webp,
    this.quality = 80,
    this.fit = ImageFit.cover,
    this.filter = ResizeFilter.catmullRom,
    this.withoutEnlargement = false,
    this.rotate = ImageRotation.none,
    this.flipHorizontal = false,
    this.flipVertical = false,
    this.grayscale = false,
    this.allowKeepDimensions = false,
    this.stripMetadata,
    this.blurSigma = 0.0,
  }) {
    if (!allowKeepDimensions && width <= 0 && height <= 0) {
      throw ArgumentError('Either width or height must be > 0.');
    }
    if (quality < 1 || quality > 100) {
      throw ArgumentError.value(quality, 'quality', 'Must be in 1..100.');
    }
    if (blurSigma < 0.0 || blurSigma > 50.0 || blurSigma.isNaN) {
      throw ArgumentError.value(
        blurSigma,
        'blurSigma',
        'Must be between 0.0 and 50.0.',
      );
    }
  }

  /// Target output width in pixels (`0` preserves aspect ratio from [height]).
  final int width;

  /// Target output height in pixels (`0` preserves aspect ratio from [width]).
  final int height;

  /// Output image format.
  final ImageFormat format;

  /// Output encoding quality in `1..100`.
  final int quality;

  /// Fitting mode when both [width] and [height] are specified.
  final ImageFit fit;

  /// Resampling filter used during resizing.
  final ResizeFilter filter;

  /// When `true`, prevents upscaling smaller source images.
  final bool withoutEnlargement;

  /// Clockwise 90-degree rotation step applied before resizing.
  final ImageRotation rotate;

  /// Whether to mirror the image horizontally.
  final bool flipHorizontal;

  /// Whether to mirror the image vertically.
  final bool flipVertical;

  /// Whether to convert the image to grayscale.
  final bool grayscale;

  /// When `true`, allows [width] and [height] to both be `0`.
  final bool allowKeepDimensions;

  /// Optional override for metadata stripping.
  final bool? stripMetadata;

  /// Optional Gaussian blur sigma (`0.0` disables blur).
  final double blurSigma;
}

/// Output DTO returned by `ImageProcessor.resize`.
class ResizedImage {
  /// Creates a [ResizedImage].
  const ResizedImage({
    required this.bytes,
    required this.width,
    required this.height,
    required this.format,
  });

  /// Encoded output image bytes.
  final Uint8List bytes;

  /// Output image width in pixels.
  final int width;

  /// Output image height in pixels.
  final int height;

  /// Output image format.
  final ImageFormat format;

  /// HTTP `Content-Type` matching [format].
  String get contentType => format.mimeType;

  /// Serializes this DTO to a versioned wire map (`PL-4`).
  Map<String, Object?> toWire() => <String, Object?>{
        'v': imageWireVersion,
        'bytes': bytes,
        'width': width,
        'height': height,
        'format': format.bit,
      };

  /// Reconstructs a [ResizedImage] from a wire map, throwing [ImageError] if
  /// the map represents a domain error or mismatched wire version.
  factory ResizedImage.fromWire(Map<String, Object?> wire) {
    _assertWireVersion(wire);
    _throwIfWireError(wire);
    final bytes = wire['bytes'];
    if (bytes is! Uint8List) {
      throw const InvalidImageInput('Missing output image bytes in wire map.');
    }
    return ResizedImage(
      bytes: bytes,
      width: wire['width'] as int? ?? 0,
      height: wire['height'] as int? ?? 0,
      format:
          ImageFormat.fromBit(wire['format'] as int? ?? ImageFormat.webp.bit),
    );
  }
}

/// Self-contained wire input for `resizeTask`.
class ResizeJob {
  /// Creates a [ResizeJob].
  const ResizeJob({
    required this.bytes,
    required this.spec,
    required this.config,
  });

  /// Raw input image bytes.
  final Uint8List bytes;

  /// Resize and transform specification.
  final ResizeSpec spec;

  /// Image domain limits and backend configuration.
  final ImageConfig config;

  /// Serializes this job to a versioned wire map (`PL-4`).
  Map<String, Object?> toWire() => <String, Object?>{
        'v': imageWireVersion,
        'bytes': bytes,
        'width': spec.width,
        'height': spec.height,
        'maxTargetWidth': config.maxTargetWidth,
        'maxTargetHeight': config.maxTargetHeight,
        'maxPixels': config.maxPixels,
        'allowedFormats': ImageFormat.bitmaskOf(config.formats),
        'outputFormat': spec.format.bit,
        'quality': spec.quality,
        'fit': spec.fit.code,
        'filter': spec.filter.code,
        'withoutEnlargement': spec.withoutEnlargement,
        'rotate': spec.rotate.degrees,
        'flipHorizontal': spec.flipHorizontal,
        'flipVertical': spec.flipVertical,
        'grayscale': spec.grayscale,
        'allowKeepDimensions': spec.allowKeepDimensions,
        'stripMetadata': spec.stripMetadata ?? config.stripMetadata,
        'blurSigma': spec.blurSigma,
        'backend': config.backend.wireName,
        if (config.libraryPath != null) 'libraryPath': config.libraryPath,
      };

  /// Reconstructs a [ResizeJob] from a wire map, validating contract version
  /// and content limits (`PL-4`, `PL-5`).
  factory ResizeJob.fromWire(Map<String, Object?> wire) {
    _assertWireVersion(wire);
    final bytes = wire['bytes'];
    if (bytes is! Uint8List || bytes.isEmpty) {
      throw const InvalidImageInput('Image payload bytes must not be empty.');
    }

    final allowedMask = wire['allowedFormats'] as int? ??
        ImageFormat.bitmaskOf(const {
          ImageFormat.jpeg,
          ImageFormat.png,
          ImageFormat.webp,
        });
    final formats = <ImageFormat>{
      for (final f in ImageFormat.values)
        if ((allowedMask & f.bit) != 0) f,
    };
    if (formats.isEmpty) {
      throw const InvalidImageInput('Allowed image formats must not be empty.');
    }

    try {
      final spec = ResizeSpec(
        width: wire['width'] as int? ?? 0,
        height: wire['height'] as int? ?? 0,
        format: ImageFormat.fromBit(
          wire['outputFormat'] as int? ?? ImageFormat.webp.bit,
        ),
        quality: wire['quality'] as int? ?? 80,
        fit: ImageFit.fromCode(wire['fit'] as int? ?? ImageFit.cover.code),
        filter: ResizeFilter.fromCode(
          wire['filter'] as int? ?? ResizeFilter.catmullRom.code,
        ),
        withoutEnlargement: wire['withoutEnlargement'] as bool? ?? false,
        rotate: ImageRotation.fromDegrees(wire['rotate'] as int? ?? 0),
        flipHorizontal: wire['flipHorizontal'] as bool? ?? false,
        flipVertical: wire['flipVertical'] as bool? ?? false,
        grayscale: wire['grayscale'] as bool? ?? false,
        allowKeepDimensions: wire['allowKeepDimensions'] as bool? ?? false,
        stripMetadata: wire['stripMetadata'] as bool? ?? true,
        blurSigma: (wire['blurSigma'] as num?)?.toDouble() ?? 0.0,
      );
      final config = ImageConfig(
        maxPixels: wire['maxPixels'] as int? ?? 40 * 1000 * 1000,
        maxTargetWidth: wire['maxTargetWidth'] as int? ?? 4096,
        maxTargetHeight: wire['maxTargetHeight'] as int? ?? 4096,
        formats: formats,
        stripMetadata: wire['stripMetadata'] as bool? ?? true,
        backend: ImageBackend.fromWireName(wire['backend'] as String?),
        libraryPath: wire['libraryPath'] as String?,
      );
      return ResizeJob(bytes: bytes, spec: spec, config: config);
    } on ArgumentError catch (e) {
      throw InvalidImageInput(e.message?.toString() ?? e.toString());
    }
  }
}

/// Self-contained wire input for `inspectTask`.
class InspectJob {
  /// Creates an [InspectJob].
  const InspectJob({
    required this.bytes,
    required this.config,
  });

  /// Raw input image bytes.
  final Uint8List bytes;

  /// Image domain limits and backend configuration.
  final ImageConfig config;

  /// Serializes this job to a versioned wire map (`PL-4`).
  Map<String, Object?> toWire() => <String, Object?>{
        'v': imageWireVersion,
        'bytes': bytes,
        'maxPixels': config.maxPixels,
        'allowedFormats': ImageFormat.bitmaskOf(config.formats),
        'backend': config.backend.wireName,
        if (config.libraryPath != null) 'libraryPath': config.libraryPath,
      };

  /// Reconstructs an [InspectJob] from a wire map (`PL-4`, `PL-5`).
  factory InspectJob.fromWire(Map<String, Object?> wire) {
    _assertWireVersion(wire);
    final bytes = wire['bytes'];
    if (bytes is! Uint8List || bytes.isEmpty) {
      throw const InvalidImageInput('Image payload bytes must not be empty.');
    }
    final allowedMask = wire['allowedFormats'] as int? ??
        ImageFormat.bitmaskOf(const {
          ImageFormat.jpeg,
          ImageFormat.png,
          ImageFormat.webp,
        });
    final formats = <ImageFormat>{
      for (final f in ImageFormat.values)
        if ((allowedMask & f.bit) != 0) f,
    };
    return InspectJob(
      bytes: bytes,
      config: ImageConfig(
        maxPixels: wire['maxPixels'] as int? ?? 40 * 1000 * 1000,
        formats: formats,
        backend: ImageBackend.fromWireName(wire['backend'] as String?),
        libraryPath: wire['libraryPath'] as String?,
      ),
    );
  }
}

/// Converts a wire map returned by `inspectTask` into [ImageInfo], throwing
/// [ImageError] if the wire map carries an error or wrong version.
ImageInfo imageInfoFromWire(Map<String, Object?> wire) {
  _assertWireVersion(wire);
  _throwIfWireError(wire);
  return ImageInfo(
    width: wire['width'] as int? ?? 0,
    height: wire['height'] as int? ?? 0,
    format: ImageFormat.fromBit(wire['format'] as int? ?? ImageFormat.webp.bit),
    bytes: wire['bytes'] as int? ?? 0,
  );
}

/// Serializes [info] to a versioned wire map (`PL-4`).
Map<String, Object?> imageInfoToWire(ImageInfo info) => <String, Object?>{
      'v': imageWireVersion,
      'width': info.width,
      'height': info.height,
      'format': info.format.bit,
      'bytes': info.bytes,
    };

void _assertWireVersion(Map<String, Object?> wire) {
  final v = wire['v'];
  if (v != imageWireVersion) {
    throw InvalidImageInput(
      'Unsupported skein_image wire version: $v (expected $imageWireVersion).',
    );
  }
}

void _throwIfWireError(Map<String, Object?> wire) {
  final errCode = wire['error'];
  if (errCode is String) {
    throw ImageError.fromWire(
      code: errCode,
      message: wire['message'] as String? ?? 'Image operation failed.',
    );
  }
}
