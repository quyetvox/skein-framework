import 'package:skein/skein.dart';

/// Root middleware applied to every route under `routes/`.
Handler middleware(Handler next) {
  return (SkeinRequest req) async {
    final res = await next(req);
    return SkeinResponse(
      statusCode: res.statusCode,
      headers: {
        ...res.headers,
        'x-request-id': req.requestId,
      },
      bodyBytes: res.bodyBytes,
    );
  };
}
