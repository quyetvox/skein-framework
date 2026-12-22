import 'dart:io';

import 'package:skein/skein.dart';
import 'package:skein_auth/skein_auth.dart';
import 'package:skein_testing/skein_testing.dart';
import 'package:test/test.dart';

void main() {
  group('skein_auth plugin contract & RBAC', () {
    test('separates authentication (401) from authorization (403)', () async {
      final verifier = StaticTokenVerifier({
        'user-token': AuthPrincipal(subject: 'u-1', roles: {'user'}),
        'admin-token': AuthPrincipal(subject: 'a-1', roles: {'admin'}),
      });

      final app = SkeinApp()..use(SkeinAuthModule(verifier: verifier));
      app.router.get('/public', (_) => SkeinResponse.json({'public': true}));

      app.router.group(
        '/api',
        (api) {
          api.get('/profile', (req) {
            final p = req.requirePrincipal();
            return SkeinResponse.json({'subject': p.subject});
          });
          api.get(
            '/admin',
            (req) =>
                SkeinResponse.json({'admin': req.requirePrincipal().subject}),
            middleware: [
              requireAnyRole({'admin'})
            ],
          );
        },
        middleware: [requireAuth(verifier)],
      );

      final client = await SkeinTestClient.start(app);
      try {
        // Public route remains accessible.
        final pub = await client.get('/public');
        expect(pub.statusCode, equals(HttpStatus.ok));

        // Missing token -> 401.
        final unauth = await client.get('/api/profile');
        expect(unauth.statusCode, equals(HttpStatus.unauthorized));

        // Invalid token -> 401.
        final invalid = await client.get(
          '/api/profile',
          headers: {'authorization': 'Bearer wrong'},
        );
        expect(invalid.statusCode, equals(HttpStatus.unauthorized));

        // Valid user token -> 200 on /profile, 403 on /admin.
        final userProfile = await client.get(
          '/api/profile',
          headers: {'authorization': 'Bearer user-token'},
        );
        expect(userProfile.statusCode, equals(HttpStatus.ok));
        expect(userProfile.jsonMap()['subject'], equals('u-1'));

        final userAdmin = await client.get(
          '/api/admin',
          headers: {'authorization': 'Bearer user-token'},
        );
        expect(userAdmin.statusCode, equals(HttpStatus.forbidden));

        // Valid admin token -> 200 on /admin.
        final adminOk = await client.get(
          '/api/admin',
          headers: {'authorization': 'Bearer admin-token'},
        );
        expect(adminOk.statusCode, equals(HttpStatus.ok));
        expect(adminOk.jsonMap()['admin'], equals('a-1'));
      } finally {
        await client.close();
      }
    });
  });
}
