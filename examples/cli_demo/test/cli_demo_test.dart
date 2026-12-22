import 'dart:io';

import 'package:skein/skein.dart';
import 'package:skein_cli/skein_cli.dart';
import 'package:skein_testing/skein_testing.dart';
import 'package:test/test.dart';

import '../bin/routes.g.dart';

void main() {
  group('generated HTTP routes & cascading middleware', () {
    late SkeinTestClient client;

    setUp(() async {
      final app = SkeinApp();
      await app.initialize();
      registerGeneratedRoutes(app);

      app.router.get('/healthz', (req) async {
        return SkeinResponse.json(const {'status': 'ok'});
      });
      app.router.get('/readyz', (req) async {
        final report = await app.health.checkReadiness(req.cancellationToken);
        return SkeinResponse.json(
          report.toJson(),
          statusCode: report.healthy ? 200 : 503,
        );
      });

      client = await SkeinTestClient.start(app);
    });

    tearDown(() async {
      await client.close();
    });

    test('GET / applies root middleware only', () async {
      final res = await client.get('/');
      expect(res.statusCode, 200);
      expect(res.jsonMap()['service'], 'cli_demo');
      expect(res.header('x-request-id'), isNotNull);
      expect(res.header('x-route-group'), isNull);
    });

    test('GET and POST /users apply root + users group middleware', () async {
      final getRes = await client.get('/users');
      expect(getRes.statusCode, 200);
      expect(getRes.jsonMap(), {'method': 'GET', 'path': '/users'});
      expect(getRes.header('x-request-id'), isNotNull);
      expect(getRes.header('x-route-group'), 'users');

      final postRes = await client.post('/users');
      expect(postRes.statusCode, 200);
      expect(postRes.jsonMap(), {'method': 'POST', 'path': '/users'});
      expect(postRes.header('x-route-group'), 'users');
    });

    test('static GET /users/me matches before dynamic /users/:id', () async {
      final res = await client.get('/users/me');
      expect(res.statusCode, 200);
      expect(res.jsonMap()['route'], 'static-me');
      expect(res.header('x-route-group'), 'users');
    });

    test('dynamic /users/:id handles GET, PATCH, DELETE and returns 405 on PUT',
        () async {
      final getRes = await client.get('/users/42');
      expect(getRes.statusCode, 200);
      expect(getRes.jsonMap(), {
        'method': 'GET',
        'route': 'dynamic-id',
        'id': '42',
      });

      final patchRes = await client.patch('/users/42');
      expect(patchRes.statusCode, 200);
      expect(patchRes.jsonMap(), {'method': 'PATCH', 'id': '42'});

      final deleteRes = await client.delete('/users/42');
      expect(deleteRes.statusCode, 200);
      expect(deleteRes.jsonMap(), {
        'method': 'DELETE',
        'id': '42',
        'deleted': true,
      });

      final putRes = await client.put('/users/42');
      expect(putRes.statusCode, 405);
      expect(putRes.header('allow'), contains('GET'));
      expect(putRes.header('allow'), contains('PATCH'));
      expect(putRes.header('allow'), contains('DELETE'));
    });

    test('health and readiness probes return 200', () async {
      expect((await client.get('/healthz')).statusCode, 200);
      expect((await client.get('/readyz')).statusCode, 200);
    });
  });

  group('full SkeinCli command verification', () {
    late StringBuffer out;
    late StringBuffer err;
    late SkeinCli cli;

    setUp(() {
      out = StringBuffer();
      err = StringBuffer();
      cli = SkeinCli(out: out, err: err);
    });

    test('--help and --version succeed', () async {
      expect(await cli.run(['--help']), 0);
      expect(out.toString(), contains('Skein CLI'));

      out.clear();
      expect(await cli.run(['--version']), 0);
      expect(out.toString().trim(), 'skein $skeinCliVersion');
    });

    test('list and generate --check succeed on examples/cli_demo', () async {
      expect(await cli.run(['list']), 0);
      final table = out.toString();
      expect(table, contains('Routes (7):'));
      expect(table, contains('/users/me'));
      expect(table, contains('/users/:id'));
      expect(table.indexOf('/users/me'), lessThan(table.indexOf('/users/:id')));

      out.clear();
      expect(await cli.run(['generate', '--check']), 0);
      expect(out.toString(), contains('up to date'));
    });

    test('create -> new -> generate --check -> generate -> build workflow',
        () async {
      final tmp = Directory.systemTemp.createTempSync('skein_cli_demo_');
      addTearDown(() {
        if (tmp.existsSync()) {
          tmp.deleteSync(recursive: true);
        }
      });

      expect(await cli.run(['create', 'sample_svc', '--dir', tmp.path]), 0);
      final projDir = '${tmp.path}/sample_svc';

      expect(
        await cli.run(['new', 'middleware', 'items', '--dir', projDir]),
        0,
      );
      expect(
        await cli.run([
          'new',
          'route',
          'items/[id]',
          '--dir',
          projDir,
          '--methods',
          'get,post',
        ]),
        0,
      );

      // Stale check fails until regenerated.
      err.clear();
      expect(await cli.run(['generate', '--check', '--dir', projDir]), 1);
      expect(err.toString(), contains('out of date'));

      expect(await cli.run(['generate', '--dir', projDir]), 0);
      expect(await cli.run(['generate', '--check', '--dir', projDir]), 0);

      // Build without --compile verifies routes and Dockerfile.
      expect(await cli.run(['build', '--dir', projDir]), 0);
      expect(File('$projDir/Dockerfile').existsSync(), isTrue);
    });

    test('detects duplicate and conflicting dynamic routes', () async {
      final tmp = Directory.systemTemp.createTempSync('skein_cli_conflict_');
      addTearDown(() {
        if (tmp.existsSync()) {
          tmp.deleteSync(recursive: true);
        }
      });

      final a = File('${tmp.path}/routes/users/[id].dart')
        ..parent.createSync(recursive: true);
      a.writeAsStringSync(
        'Future<SkeinResponse> get(SkeinRequest req) async => SkeinResponse.ok();',
      );
      final b = File('${tmp.path}/routes/users/[userId].dart')
        ..parent.createSync(recursive: true);
      b.writeAsStringSync(
        'Future<SkeinResponse> get(SkeinRequest req) async => SkeinResponse.ok();',
      );

      err.clear();
      expect(await cli.run(['generate', '--dir', tmp.path]), 1);
      expect(err.toString(), contains('Duplicate/conflicting route'));
    });
  });
}
