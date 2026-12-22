import 'dart:io';
import 'dart:math';

import 'package:skein/skein.dart';
import 'package:skein_static/skein_static.dart';
import 'package:skein_testing/skein_testing.dart';
import 'package:test/test.dart';

void main() {
  late Directory tempDir;
  late Directory publicDir;
  late Directory secretDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('skein_static_test_');
    publicDir = Directory('${tempDir.path}/public')..createSync();
    secretDir = Directory('${tempDir.path}/secret')..createSync();

    File('${publicDir.path}/index.html')
        .writeAsStringSync('<h1>Hello Skein</h1>');
    Directory('${publicDir.path}/assets').createSync();
    File('${publicDir.path}/assets/app.js')
        .writeAsStringSync('console.log("ok");');
    File('${publicDir.path}/.env').writeAsStringSync('SECRET=nope');
    File('${secretDir.path}/passwords.txt').writeAsStringSync('hunter2');

    // Symlink pointing outside rootDir.
    Link('${publicDir.path}/escape.txt')
        .createSync('${secretDir.path}/passwords.txt');
  });

  tearDown(() {
    tempDir.deleteSync(recursive: true);
  });

  test('serves files with MIME types, Cache-Control, HEAD, and ETag/304',
      () async {
    final app = SkeinApp()
      ..use(SkeinStaticModule(StaticFilesConfig(rootDir: publicDir.path)));
    app.router.get('/api/ping', (_) => SkeinResponse.text('pong'));

    final client = await SkeinTestClient.start(app);
    addTearDown(client.close);

    final indexRes = await client.get('/');
    expect(indexRes.statusCode, HttpStatus.ok);
    expect(indexRes.body, '<h1>Hello Skein</h1>');
    expect(indexRes.headers['content-type'], contains('text/html'));
    expect(indexRes.headers['cache-control'], 'no-cache');
    expect(indexRes.headers['x-content-type-options'], 'nosniff');

    final jsRes = await client.get('/assets/app.js');
    expect(jsRes.statusCode, HttpStatus.ok);
    expect(jsRes.body, 'console.log("ok");');
    expect(jsRes.headers['content-type'], contains('text/javascript'));
    expect(jsRes.headers['cache-control'], 'public, max-age=3600');
    final etag = jsRes.headers['etag'];
    expect(etag, isNotNull);

    final notModified = await client.get(
      '/assets/app.js',
      headers: {'if-none-match': etag!},
    );
    expect(notModified.statusCode, HttpStatus.notModified);
    expect(notModified.body, isEmpty);

    final headRes = await client.send('HEAD', '/assets/app.js');
    expect(headRes.statusCode, HttpStatus.ok);
    expect(headRes.body, isEmpty);
    expect(headRes.headers['content-length'], '${'console.log("ok");'.length}');

    final apiRes = await client.get('/api/ping');
    expect(apiRes.statusCode, HttpStatus.ok);
    expect(apiRes.body, 'pong');
  });

  test('supports urlPrefix and SPA fallback while excluding API prefixes',
      () async {
    final app = SkeinApp()
      ..use(
        SkeinStaticModule(
          StaticFilesConfig(
            rootDir: publicDir.path,
            spaFallback: true,
            excludePrefixes: const ['/api'],
          ),
        ),
      );
    app.router.get('/api/health', (_) => SkeinResponse.text('ok'));

    final client = await SkeinTestClient.start(app);
    addTearDown(client.close);

    final spaRes = await client.get('/dashboard/users/42');
    expect(spaRes.statusCode, HttpStatus.ok);
    expect(spaRes.body, '<h1>Hello Skein</h1>');
    expect(spaRes.headers['cache-control'], 'no-cache');

    final missingApi = await client.get('/api/does-not-exist');
    expect(missingApi.statusCode, HttpStatus.notFound);
  });

  test('blocks path traversal, dotfiles, and symlink escapes', () async {
    final app = SkeinApp()
      ..use(SkeinStaticModule(StaticFilesConfig(rootDir: publicDir.path)));

    final client = await SkeinTestClient.start(app);
    addTearDown(client.close);

    final blockedPaths = [
      '/.env',
      '/../secret/passwords.txt',
      '/%2e%2e/secret/passwords.txt',
      '/assets/..%2f..%2fsecret/passwords.txt',
      r'/..\secret\passwords.txt',
      '/escape.txt',
    ];

    for (final path in blockedPaths) {
      final res = await client.get(path);
      expect(res.statusCode, HttpStatus.notFound, reason: 'path=$path');
      expect(res.body, isNot(contains('hunter2')), reason: 'path=$path');
      expect(res.body, isNot(contains('SECRET=nope')), reason: 'path=$path');
    }
  });

  test('property: randomized traversal attempts never leak secret dir',
      () async {
    final app = SkeinApp()
      ..use(SkeinStaticModule(StaticFilesConfig(rootDir: publicDir.path)));

    final client = await SkeinTestClient.start(app);
    addTearDown(client.close);

    final rng = Random(42);
    const tokens = ['..', '%2e%2e', '.', '.env', 'secret', 'passwords.txt'];
    for (var i = 0; i < 25; i++) {
      final len = 1 + rng.nextInt(4);
      final segments = List.generate(
        len,
        (_) => tokens[rng.nextInt(tokens.length)],
      );
      final path = '/${segments.join('/')}';
      final res = await client.get(path);
      expect(res.body, isNot(contains('hunter2')), reason: 'path=$path');
      expect(res.body, isNot(contains('SECRET=nope')), reason: 'path=$path');
    }
  });

  test('throws ArgumentError when rootDir does not exist', () {
    expect(
      () => StaticFilesHandler(
        StaticFilesConfig(rootDir: '${tempDir.path}/missing'),
      ),
      throwsA(isA<ArgumentError>()),
    );
  });
}
