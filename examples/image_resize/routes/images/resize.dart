import 'package:skein/skein.dart';
import 'package:skein_image/skein_image.dart';

import 'package:image_resize_example/application/resize_use_case.dart';
import 'package:image_resize_example/http/error_mapper.dart';

/// `POST /images/resize?w=800&h=0&format=webp&q=80`
Future<SkeinResponse> post(SkeinRequest req) => handleRoute(() async {
      final bytes = await req.readBytes(maxBytes: 20 * 1024 * 1024);
      final width = int.tryParse(req.query['w'] ?? '') ?? 0;
      final height = int.tryParse(req.query['h'] ?? '') ?? 0;
      final quality = int.tryParse(req.query['q'] ?? '') ?? 80;
      final format = _parseFormat(req.query['format']);

      final out = await req.container.get<ResizeImageUseCase>().resize(
            bytes,
            width: width > 0 || height > 0 ? width : 800,
            height: height,
            format: format,
            quality: quality.clamp(1, 100),
          );

      return SkeinResponse.bytes(
        out.bytes,
        contentType: out.contentType,
        headers: {
          'x-image-width': out.width.toString(),
          'x-image-height': out.height.toString(),
        },
      );
    });

ImageFormat _parseFormat(String? value) {
  return switch (value?.toLowerCase()) {
    'jpeg' || 'jpg' => ImageFormat.jpeg,
    'png' => ImageFormat.png,
    _ => ImageFormat.webp,
  };
}
