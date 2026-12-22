import 'package:skein/skein.dart';

import 'package:image_resize_example/application/resize_use_case.dart';
import 'package:image_resize_example/http/error_mapper.dart';

/// `POST /images/inspect` — header-only inspection without full pixel decode.
Future<SkeinResponse> post(SkeinRequest req) => handleRoute(() async {
      final bytes = await req.readBytes(maxBytes: 20 * 1024 * 1024);
      final info = await req.container.get<ResizeImageUseCase>().inspect(bytes);
      return SkeinResponse.json(info.toJson());
    });
