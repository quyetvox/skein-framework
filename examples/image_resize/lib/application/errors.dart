/// Application-level errors independent of Core `Worker` and HTTP (`AP-5`).
sealed class AppError implements Exception {
  const AppError(this.message);

  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

final class AppPayloadTooLarge extends AppError {
  const AppPayloadTooLarge([
    super.message = 'Request body exceeds maximum allowed size.',
  ]);
}

final class AppUnsupportedFormat extends AppError {
  const AppUnsupportedFormat([super.message = 'Unsupported image format.']);
}

final class AppInvalidImage extends AppError {
  const AppInvalidImage([super.message = 'Invalid or corrupt image input.']);
}

final class AppOverloaded extends AppError {
  const AppOverloaded([
    super.message = 'Service is temporarily overloaded. Please retry later.',
  ]);
}

final class AppTimeout extends AppError {
  const AppTimeout([super.message = 'Image processing timed out.']);
}

final class AppInternalError extends AppError {
  const AppInternalError([super.message = 'Internal image processing error.']);
}
