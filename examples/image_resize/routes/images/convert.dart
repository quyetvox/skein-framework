import 'package:skein/skein.dart';
import 'package:skein_image/skein_image.dart';

import 'package:image_resize_example/application/resize_use_case.dart';
import 'package:image_resize_example/http/error_mapper.dart';

/// `POST /images/convert?format=png&q=80`
Future<SkeinResponse> post(SkeinRequest req) => handleRoute(() async {
      final bytes = await req.readBytes(maxBytes: 20 * 1024 * 1024);
      final quality = int.tryParse(req.query['q'] ?? '') ?? 80;
      final format = switch (req.query['format']?.toLowerCase()) {
        'jpeg' || 'jpg' => ImageFormat.jpeg,
        'png' => ImageFormat.png,
        _ => ImageFormat.webp,
      };

      final out = await req.container.get<ResizeImageUseCase>().resize(
            bytes,
            width: 0,
            height: 0,
            format: format,
            quality: quality.clamp(1, 100),
            allowKeepDimensions: true,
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
