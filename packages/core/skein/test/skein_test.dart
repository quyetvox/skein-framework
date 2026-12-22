import 'dart:convert';
import 'dart:io';

import 'package:skein/skein.dart';
import 'package:test/test.dart';

class _Counter {
  _Counter(this.id);
  final int id;
}

class _TrackingModule extends SkeinModule {
  _TrackingModule(
    this.name,
    this.events, {
    this.dependsOn = const [],
  });

  @override
  final String name;

  @override
  final List<String> dependsOn;

  final List<String> events;

  @override
  void register(Container container) {
    events.add('register:$name');
  }

  @override
  void boot(SkeinApp app) {
    events.add('boot:$name');
  }

  @override
  void dispose() {
    events.add('dispose:$name');
  }
}

void main() {
  group('Container', () {
    test('registers and resolves singletons, lazy singletons, and factories',
        () {
      final container = Container();
      expect(container.has<String>(), isFalse);
      expect(container.tryGet<String>(), isNull);
      expect(() => container.get<String>(), throwsStateError);

      container.registerSingleton<String>('skein');
      expect(container.has<String>(), isTrue);
      expect(container.get<String>(), equals('skein'));

      var lazyCalls = 0;
      container.registerLazySingleton<_Counter>((_) {
        lazyCalls++;
        return _Counter(lazyCalls);
      });
      final first = container.get<_Counter>();
      final second = container.get<_Counter>();
      expect(identical(first, second), isTrue);
      expect(lazyCalls, equals(1));

      var factoryCalls = 0;
      container.registerFactory<_Counter>((_) {
        factoryCalls++;
        return _Counter(factoryCalls);
      });
      final a = container.get<_Counter>();
      final b = container.get<_Counter>();
      expect(a.id, equals(1));
      expect(b.id, equals(2));
    });
  });

  group('SkeinModule lifecycle', () {
    test('registers, boots in dependency order, and disposes in reverse',
        () async {
      final events = <String>[];
      final app = SkeinApp()
        ..use(_TrackingModule('auth', events, dependsOn: ['db']))
        ..use(_TrackingModule('db', events));

      await app.initialize();
      expect(
        events,
        equals(['register:db', 'register:auth', 'boot:db', 'boot:auth']),
      );

      await app.close();
      expect(
        events,
        equals([
          'register:db',
          'register:auth',
          'boot:db',
          'boot:auth',
          'dispose:auth',
          'dispose:db',
        ]),
      );
    });

    test('throws on missing module dependency', () async {
      final app = SkeinApp()
        ..use(_TrackingModule('auth', [], dependsOn: ['missing']));
      await expectLater(app.initialize(), throwsStateError);
    });

    test('throws on circular module dependency', () async {
      final app = SkeinApp()
        ..use(_TrackingModule('a', [], dependsOn: ['b']))
        ..use(_TrackingModule('b', [], dependsOn: ['a']));
      await expectLater(app.initialize(), throwsStateError);
    });

    test('throws on duplicate module name', () {
      final app = SkeinApp()..use(_TrackingModule('core', []));
      expect(() => app.use(_TrackingModule('core', [])), throwsArgumentError);
    });
  });

  group('SkeinApp HTTP', () {
    late SkeinApp app;
    late HttpServer server;
    late HttpClient client;

    setUp(() async {
      app = SkeinApp(
        config: const SkeinConfig(maxBodyBytes: 64),
      );
      app.useMiddleware((next) {
        return (req) async {
          final res = await next(req);
          return res.withHeaders({'x-powered-by-test': 'skein'});
        };
      });
      app.router.get('/health', (_) => SkeinResponse.json({'status': 'ok'}));
      app.router.get(
        '/users/:id',
        (req) => SkeinResponse.json({'id': req.param('id')}),
      );
      app.router.post('/echo', (req) async {
        final body = await req.readJson();
        return SkeinResponse.json({'received': body});
      });

      server = await app.start(port: 0);
      client = HttpClient();
    });

    tearDown(() async {
      client.close(force: true);
      await app.close(force: true);
    });

    Uri url(String path) =>
        Uri.parse('http://${server.address.host}:${server.port}$path');

    test('handles GET route with default security headers and middleware',
        () async {
      final req = await client.getUrl(url('/health'));
      final res = await req.close();
      final body = await utf8.decodeStream(res);

      expect(res.statusCode, equals(HttpStatus.ok));
      expect(jsonDecode(body), equals({'status': 'ok'}));
      expect(res.headers.value('x-content-type-options'), equals('nosniff'));
      expect(res.headers.value('x-frame-options'), equals('DENY'));
      expect(res.headers.value('referrer-policy'), equals('no-referrer'));
      expect(res.headers.value('x-powered-by-test'), equals('skein'));
    });

    test('extracts route parameters', () async {
      final req = await client.getUrl(url('/users/42'));
      final res = await req.close();
      final body = await utf8.decodeStream(res);

      expect(res.statusCode, equals(HttpStatus.ok));
      expect(jsonDecode(body), equals({'id': '42'}));
    });

    test('returns 404 for unknown route and 405 for disallowed method',
        () async {
      final notFoundReq = await client.getUrl(url('/nope'));
      final notFoundRes = await notFoundReq.close();
      await notFoundRes.drain<void>();
      expect(notFoundRes.statusCode, equals(HttpStatus.notFound));

      final methodReq = await client.postUrl(url('/health'));
      final methodRes = await methodReq.close();
      await methodRes.drain<void>();
      expect(methodRes.statusCode, equals(HttpStatus.methodNotAllowed));
      expect(methodRes.headers.value(HttpHeaders.allowHeader), equals('GET'));
    });

    test('parses JSON body, rejects invalid JSON, and enforces maxBodyBytes',
        () async {
      final okReq = await client.postUrl(url('/echo'));
      okReq.write(jsonEncode({'hello': 'skein'}));
      final okRes = await okReq.close();
      final okBody = await utf8.decodeStream(okRes);
      expect(okRes.statusCode, equals(HttpStatus.ok));
      expect(
        jsonDecode(okBody),
        equals({
          'received': {'hello': 'skein'},
        }),
      );

      final badReq = await client.postUrl(url('/echo'));
      badReq.write('{not-json');
      final badRes = await badReq.close();
      await badRes.drain<void>();
      expect(badRes.statusCode, equals(HttpStatus.badRequest));

      final bigReq = await client.postUrl(url('/echo'));
      bigReq.write('a' * 128);
      final bigRes = await bigReq.close();
      await bigRes.drain<void>();
      expect(bigRes.statusCode, equals(HttpStatus.requestEntityTooLarge));
    });
  });
}
