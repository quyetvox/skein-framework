// GENERATED CODE - DO NOT MODIFY BY HAND.
// Run: skein generate

import 'package:skein/skein.dart';
import '../routes/_middleware.dart' as mw_0;
import '../routes/users/_middleware.dart' as mw_1;
import '../routes/index.dart' as r_0;
import '../routes/users/index.dart' as r_1;
import '../routes/users/me.dart' as r_2;
import '../routes/users/[id].dart' as r_3;

/// Registers all routes discovered under `routes/` onto [app].
void registerGeneratedRoutes(SkeinApp app) {
  app.router.get('/', mw_0.middleware(r_0.get));
  app.router.get('/users', mw_0.middleware(mw_1.middleware(r_1.get)));
  app.router.post('/users', mw_0.middleware(mw_1.middleware(r_1.post)));
  app.router.get('/users/me', mw_0.middleware(mw_1.middleware(r_2.get)));
  app.router.get(
      '/users/:id',
      mw_0.middleware(
          mw_1.middleware((req) => r_3.get(req, id: req.params['id']!))));
  app.router.patch(
      '/users/:id',
      mw_0.middleware(
          mw_1.middleware((req) => r_3.patch(req, id: req.params['id']!))));
  app.router.delete(
      '/users/:id',
      mw_0.middleware(
          mw_1.middleware((req) => r_3.delete(req, id: req.params['id']!))));
}
