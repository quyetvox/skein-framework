import 'package:skein/skein.dart';

/// Group middleware applied to all routes under `routes/images/`.
Handler middleware(Handler next) {
  return (SkeinRequest req) async {
    final res = await next(req);
    return SkeinResponse(
      statusCode: res.statusCode,
      headers: {
        ...res.headers,
        'x-route-group': 'images',
      },
      bodyBytes: res.bodyBytes,
    );
  };
}
