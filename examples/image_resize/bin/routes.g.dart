// GENERATED CODE - DO NOT MODIFY BY HAND.
// Run: dart run tool/generate_routes.dart

import 'package:skein/skein.dart';
import '../routes/_middleware.dart' as mw_0;
import '../routes/images/_middleware.dart' as mw_1;
import '../routes/images/convert.dart' as r_0;
import '../routes/images/inspect.dart' as r_1;
import '../routes/images/resize.dart' as r_2;
import '../routes/index.dart' as r_3;

/// Registers all routes discovered under `routes/` onto [app].
void registerGeneratedRoutes(SkeinApp app) {
  app.router
      .post('/images/convert', mw_0.middleware(mw_1.middleware(r_0.post)));
  app.router
      .post('/images/inspect', mw_0.middleware(mw_1.middleware(r_1.post)));
  app.router.post('/images/resize', mw_0.middleware(mw_1.middleware(r_2.post)));
  app.router.get('/', mw_0.middleware(r_3.get));
}
