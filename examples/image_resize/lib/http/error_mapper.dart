import 'package:skein/skein.dart';

import '../application/errors.dart';

/// Translates [AppError] into HTTP exceptions for Skein's error pipeline
/// (`AP-5`). Only the HTTP/route layer knows about status codes.
HttpException appErrorToHttp(AppError error) {
  return switch (error) {
    AppPayloadTooLarge() => const PayloadTooLargeException(0),
    AppUnsupportedFormat() => UnsupportedMediaTypeException(error.message),
    AppInvalidImage() => UnprocessableEntityException(error.message),
    AppOverloaded() => ServiceUnavailableException(error.message),
    AppTimeout() => GatewayTimeoutException(error.message),
    AppInternalError() => HttpException(
        statusCode: 500,
        title: 'Internal Server Error',
        detail: error.message,
      ),
  };
}

/// Convenience helper for route handlers to catch [AppError] cleanly.
Future<SkeinResponse> handleRoute(Future<SkeinResponse> Function() fn) async {
  try {
    return await fn();
  } on AppError catch (e) {
    throw appErrorToHttp(e);
  }
}
