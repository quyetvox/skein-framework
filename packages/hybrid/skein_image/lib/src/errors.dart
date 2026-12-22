/// Base class for domain errors owned by `skein_image` (`PL-8`).
///
/// These errors are independent of HTTP status codes and `Worker`.
/// The host project translates them into application errors and HTTP statuses.
sealed class ImageError implements Exception {
  /// Creates an [ImageError].
  const ImageError({
    required this.code,
    required this.message,
  });

  /// Stable machine-readable error code safe to transmit over wire maps.
  final String code;

  /// Human-readable error message.
  final String message;

  /// Reconstructs an [ImageError] from wire error fields.
  factory ImageError.fromWire({
    required String code,
    required String message,
  }) {
    return switch (code) {
      UnsupportedImageFormat.errorCode => UnsupportedImageFormat(message),
      ImageLimitExceeded.errorCode => ImageLimitExceeded(message),
      InvalidImageInput.errorCode => InvalidImageInput(message),
      _ => ImageInternalError(message),
    };
  }

  @override
  String toString() => '$runtimeType($code): $message';
}

/// Thrown when input bytes are corrupt, malformed, or wire contract is invalid.
final class InvalidImageInput extends ImageError {
  /// Canonical wire error code.
  static const String errorCode = 'invalid_input';

  /// Creates an [InvalidImageInput].
  const InvalidImageInput([String message = 'Invalid or corrupt image input.'])
      : super(code: errorCode, message: message);
}

/// Thrown when the detected image format is not in the allowed set.
final class UnsupportedImageFormat extends ImageError {
  /// Canonical wire error code.
  static const String errorCode = 'unsupported_format';

  /// Creates an [UnsupportedImageFormat].
  const UnsupportedImageFormat([
    String message = 'Unsupported image format.',
  ]) : super(code: errorCode, message: message);
}

/// Thrown when image dimensions or target size exceed configured limits.
final class ImageLimitExceeded extends ImageError {
  /// Canonical wire error code.
  static const String errorCode = 'limit_exceeded';

  /// Creates an [ImageLimitExceeded].
  const ImageLimitExceeded([
    String message = 'Image exceeds configured pixel or dimension limits.',
  ]) : super(code: errorCode, message: message);
}

/// Thrown when an unexpected internal or native backend error occurs.
final class ImageInternalError extends ImageError {
  /// Canonical wire error code.
  static const String errorCode = 'internal_error';

  /// Creates an [ImageInternalError].
  const ImageInternalError([
    String message = 'Internal image processing error.',
  ]) : super(code: errorCode, message: message);
}
