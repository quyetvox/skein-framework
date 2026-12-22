import 'dart:io';
import 'dart:math';

import 'package:skein_cli/skein_cli.dart';
import 'package:test/test.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('skein_cli_scanner_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  void writeFile(String rel, String content) {
    final file = File('${tempDir.path}/$rel');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  }

  group('filePathToRoutePath & extractRouteParams', () {
    test('maps index, nested, and dynamic segments', () {
      expect(filePathToRoutePath('routes/index.dart'), '/');
      expect(filePathToRoutePath('routes/users/index.dart'), '/users');
      expect(filePathToRoutePath('routes/users/[id].dart'), '/users/:id');
      expect(
        filePathToRoutePath(r'routes\users\[userId]\posts\[postId].dart'),
        '/users/:userId/posts/:postId',
      );
      expect(filePathToRoutePath('routes/health.dart'), '/health');

      expect(extractRouteParams('/'), isEmpty);
      expect(extractRouteParams('/users/me'), isEmpty);
      expect(extractRouteParams('/users/:id'), ['id']);
      expect(
        extractRouteParams('/users/:userId/posts/:postId'),
        ['userId', 'postId'],
      );
    });
  });

  group('detectHttpMethods & detectHttpMethodHandlers', () {
    test('detects top-level methods and ignores comments', () {
      const source = '''
import 'package:skein/skein.dart';

// Future<SkeinResponse> delete(SkeinRequest req) async => ...
/*
Future<SkeinResponse> patch(SkeinRequest req) async => ...
*/
Future<SkeinResponse> post(SkeinRequest req) async => SkeinResponse.ok();
Future<SkeinResponse> get(SkeinRequest req) async => SkeinResponse.ok();
''';
      expect(detectHttpMethods(source), ['get', 'post']);
    });

    test('extracts declared named String path parameters', () {
      const source = '''
import 'package:skein/skein.dart';

Future<SkeinResponse> get(
  SkeinRequest req, {
  required String userId,
  required String postId,
}) async => SkeinResponse.ok();

Future<SkeinResponse> delete(SkeinRequest req) async => SkeinResponse.ok();
''';
      expect(
        detectHttpMethodHandlers(source),
        {
          'get': ['userId', 'postId'],
          'delete': <String>[],
        },
      );
    });
  });

  group('RouteScanner', () {
    test('orders static routes before dynamic params and cascades middleware',
        () {
      writeFile(
          'routes/_middleware.dart', 'Handler middleware(Handler n) => n;');
      writeFile(
        'routes/users/_middleware.dart',
        'Handler middleware(Handler n) => n;',
      );
      writeFile('routes/users/_helper.dart', 'void helper() {}');
      writeFile(
        'routes/users/[id].dart',
        'Future<SkeinResponse> get(SkeinRequest r) async => SkeinResponse.ok();',
      );
      writeFile(
        'routes/users/me.dart',
        'Future<SkeinResponse> get(SkeinRequest r) async => SkeinResponse.ok();',
      );
      writeFile(
        'routes/index.dart',
        'Future<SkeinResponse> get(SkeinRequest r) async => SkeinResponse.ok();',
      );

      final manifest = const RouteScanner().scan(tempDir);
      final paths = manifest.registrations.map((r) => r.routePath).toList();

      expect(paths, ['/', '/users/me', '/users/:id']);
      expect(manifest.registrations[0].middlewareAliases, ['mw_0']);
      expect(manifest.registrations[1].middlewareAliases, ['mw_0', 'mw_1']);
      expect(manifest.registrations[2].middlewareAliases, ['mw_0', 'mw_1']);
    });

    test('rejects exact duplicate routes', () {
      writeFile(
        'routes/users.dart',
        'Future<SkeinResponse> get(SkeinRequest r) async => SkeinResponse.ok();',
      );
      writeFile(
        'routes/users/index.dart',
        'Future<SkeinResponse> get(SkeinRequest r) async => SkeinResponse.ok();',
      );

      expect(
        () => const RouteScanner().scan(tempDir),
        throwsA(isA<RouteScanException>()),
      );
    });

    test('rejects structurally conflicting dynamic param routes', () {
      writeFile(
        'routes/users/[id].dart',
        'Future<SkeinResponse> get(SkeinRequest r) async => SkeinResponse.ok();',
      );
      writeFile(
        'routes/users/[userId].dart',
        'Future<SkeinResponse> get(SkeinRequest r) async => SkeinResponse.ok();',
      );

      expect(
        () => const RouteScanner().scan(tempDir),
        throwsA(isA<RouteScanException>()),
      );
    });

    test('property: route generation is deterministic and idempotent', () {
      final rng = Random(42);
      const staticNames = ['alpha', 'beta', 'me', 'search', 'status'];
      const methods = ['get', 'post', 'put', 'delete'];

      for (var trial = 0; trial < 20; trial++) {
        final dir = Directory('${tempDir.path}/trial_$trial')..createSync();
        final count = 3 + rng.nextInt(5);
        final used = <String>{};

        for (var i = 0; i < count; i++) {
          final name = staticNames[rng.nextInt(staticNames.length)];
          if (!used.add(name)) {
            continue;
          }
          final method = methods[rng.nextInt(methods.length)];
          final file = File('${dir.path}/routes/$name.dart')
            ..parent.createSync(recursive: true);
          file.writeAsStringSync(
            'Future<SkeinResponse> $method(SkeinRequest r) async => '
            'SkeinResponse.ok();',
          );
        }

        // Also add a dynamic route to verify static-before-dynamic invariant.
        File('${dir.path}/routes/[id].dart')
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(
            'Future<SkeinResponse> get(SkeinRequest r) async => '
            'SkeinResponse.ok();',
          );

        const generator = RouteGenerator();
        final first = generator.generate(dir);
        final second = generator.generate(dir);

        expect(first.changed, isTrue);
        expect(second.changed, isFalse);
        expect(first.content, equals(second.content));

        // Invariant: dynamic `/:id` must appear after all single-segment static routes.
        final regs = first.manifest.registrations;
        final dynamicIdx = regs.indexWhere((r) => r.routePath == '/:id');
        expect(dynamicIdx, equals(regs.length - 1));
      }
    });
  });

  group('RouteGenerator named path params', () {
    test('binds declared named params and cascades folder middleware', () {
      writeFile(
          'routes/_middleware.dart', 'Handler middleware(Handler n) => n;');
      writeFile(
        'routes/[userId]/_middleware.dart',
        'Handler middleware(Handler n) => n;',
      );
      writeFile(
        'routes/[userId]/index.dart',
        'Future<SkeinResponse> get(SkeinRequest req) async => SkeinResponse.ok();',
      );
      writeFile(
        'routes/[userId]/profile.dart',
        '''
Future<SkeinResponse> get(
  SkeinRequest req, {
  required String userId,
}) async => SkeinResponse.ok();
''',
      );
      writeFile(
        'routes/[userId]/password.dart',
        '''
Future<SkeinResponse> patch(
  SkeinRequest req, {
  required String userId,
}) async => SkeinResponse.ok();
''',
      );

      final result = const RouteGenerator().generate(tempDir);
      expect(
        result.content,
        contains(
          "app.router.get('/:userId', mw_0.middleware(mw_1.middleware(r_0.get)));",
        ),
      );
      expect(
        result.content,
        contains(
          "app.router.get('/:userId/profile', mw_0.middleware(mw_1.middleware((req) => r_2.get(req, userId: req.params['userId']!))));",
        ),
      );
      expect(
        result.content,
        contains(
          "app.router.patch('/:userId/password', mw_0.middleware(mw_1.middleware((req) => r_1.patch(req, userId: req.params['userId']!))));",
        ),
      );
    });

    test('rejects handler declaring unknown path parameter', () {
      writeFile(
        'routes/[userId]/profile.dart',
        '''
Future<SkeinResponse> get(
  SkeinRequest req, {
  required String userid,
}) async => SkeinResponse.ok();
''',
      );

      expect(
        () => const RouteScanner().scan(tempDir),
        throwsA(
          isA<RouteScanException>().having(
            (e) => e.message,
            'message',
            contains('unknown path parameter "userid"'),
          ),
        ),
      );
    });
  });

  group('RouteGenerator relative imports', () {
    test('computes correct relative imports for nested output paths', () {
      writeFile(
          'routes/_middleware.dart', 'Handler middleware(Handler n) => n;');
      writeFile(
        'routes/index.dart',
        'Future<SkeinResponse> get(SkeinRequest r) async => SkeinResponse.ok();',
      );

      final result = const RouteGenerator().generate(
        tempDir,
        outputRelativePath: 'lib/generated/routes.g.dart',
      );

      expect(
          result.content, contains("import '../../routes/_middleware.dart'"));
      expect(result.content, contains("import '../../routes/index.dart'"));
    });
  });
}
