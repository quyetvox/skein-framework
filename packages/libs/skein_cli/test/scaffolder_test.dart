import 'dart:io';

import 'package:skein_cli/skein_cli.dart';
import 'package:test/test.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('skein_cli_scaffolder_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('validation', () {
    test('rejects invalid project names', () {
      for (final bad in ['MyApp', '123app', 'my-app', '../evil', '']) {
        expect(
          () => SkeinScaffolder.validateProjectName(bad),
          throwsA(isA<ScaffoldException>()),
          reason: 'Expected "$bad" to be rejected',
        );
      }
    });

    test('rejects path traversal segments', () {
      for (final bad in ['../secret', 'users/../admin', 'users/./id']) {
        expect(
          () => SkeinScaffolder.normalizeRouteSubpath(bad),
          throwsA(isA<ScaffoldException>()),
          reason: 'Expected "$bad" to be rejected',
        );
      }
    });

    test('normalizes valid route subpaths', () {
      expect(
        SkeinScaffolder.normalizeRouteSubpath('/routes/users/[id].dart/'),
        'users/[id]',
      );
      expect(SkeinScaffolder.normalizeRouteSubpath('routes/'), '');
    });
  });

  group('createProject', () {
    test('scaffolds complete runnable project layout with routes.g.dart', () {
      final projectDir = const SkeinScaffolder().createProject(
        projectName: 'demo_api',
        parentDir: tempDir,
        skeinPath: '../../packages/core/skein',
      );

      for (final rel in [
        'pubspec.yaml',
        'analysis_options.yaml',
        'Dockerfile',
        'README.md',
        'bin/server.dart',
        'bin/routes.g.dart',
        'routes/_middleware.dart',
        'routes/index.dart',
      ]) {
        expect(
          File('${projectDir.path}/$rel').existsSync(),
          isTrue,
          reason: 'Expected $rel to exist',
        );
      }

      final check = const RouteGenerator().generate(
        projectDir,
        checkOnly: true,
      );
      expect(check.changed, isFalse);
    });
  });

  group('createRoute & createMiddleware', () {
    test('creates route with multiple methods and refuses overwrite', () {
      final scaffolder = const SkeinScaffolder();
      final routeFile = scaffolder.createRoute(
        projectDir: tempDir,
        routeSubpath: 'users/[id]',
        methods: ['get', 'patch', 'delete'],
      );

      final content = routeFile.readAsStringSync();
      expect(content, contains('Future<SkeinResponse> get('));
      expect(content, contains('Future<SkeinResponse> patch('));
      expect(content, contains('Future<SkeinResponse> delete('));
      expect(content, contains('required String id,'));

      final staticFile = scaffolder.createRoute(
        projectDir: tempDir,
        routeSubpath: 'health',
      );
      expect(
        staticFile.readAsStringSync(),
        contains('Future<SkeinResponse> get(SkeinRequest req) async {'),
      );

      expect(
        () => scaffolder.createRoute(
          projectDir: tempDir,
          routeSubpath: 'users/[id]',
        ),
        throwsA(isA<ScaffoldException>()),
      );
    });

    test('creates nested middleware and refuses overwrite', () {
      final scaffolder = const SkeinScaffolder();
      final mwFile = scaffolder.createMiddleware(
        projectDir: tempDir,
        routeSubpath: 'api/v1',
      );

      expect(mwFile.path, endsWith('routes/api/v1/_middleware.dart'));
      expect(mwFile.readAsStringSync(),
          contains('Handler middleware(Handler next)'));

      expect(
        () => scaffolder.createMiddleware(
          projectDir: tempDir,
          routeSubpath: 'api/v1',
        ),
        throwsA(isA<ScaffoldException>()),
      );
    });
  });
}
