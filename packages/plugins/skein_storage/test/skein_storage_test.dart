import 'dart:io';
import 'dart:typed_data';

import 'package:skein/skein.dart';
import 'package:skein_storage/skein_storage.dart';
import 'package:skein_testing/skein_testing.dart';
import 'package:test/test.dart';

void main() {
  test('validateObjectKey blocks path traversal and unsafe characters', () {
    expect(() => validateObjectKey(''), throwsArgumentError);
    expect(() => validateObjectKey('/abs/path'), throwsArgumentError);
    expect(() => validateObjectKey('../secret'), throwsArgumentError);
    expect(() => validateObjectKey('a/../b'), throwsArgumentError);
    expect(() => validateObjectKey(r'a\b'), throwsArgumentError);
    expect(() => validateObjectKey('a//b'), throwsArgumentError);
    expect(() => validateObjectKey('a\u0000b'), throwsArgumentError);
    expect(validateObjectKey('uploads/2026/avatar.png'),
        'uploads/2026/avatar.png');
  });

  test('LocalDiskStorage persists, reads, deletes, and enforces limits',
      () async {
    final dir = await Directory.systemTemp.createTemp('skein_storage_test_');
    addTearDown(() => dir.delete(recursive: true));

    final storage = LocalDiskStorage(
      dir,
      maxFileBytes: 10,
      allowedContentTypes: {'text/plain'},
    );
    addTearDown(storage.close);

    await expectLater(
      storage.put('big.txt', Uint8List(11), contentType: 'text/plain'),
      throwsArgumentError,
    );
    await expectLater(
      storage.put('bad.exe', Uint8List(2),
          contentType: 'application/octet-stream'),
      throwsArgumentError,
    );

    final info = await storage.put(
      'notes/hello.txt',
      Uint8List.fromList('hello'.codeUnits),
      contentType: 'text/plain; charset=utf-8',
    );
    expect(info.sizeBytes, 5);
    expect(info.contentType, 'text/plain');
    expect(await storage.exists('notes/hello.txt'), isTrue);

    final obj = await storage.get('notes/hello.txt');
    expect(obj, isNotNull);
    expect(String.fromCharCodes(obj!.bytes), 'hello');

    expect(await storage.delete('notes/hello.txt'), isTrue);
    expect(await storage.delete('notes/hello.txt'), isFalse);
    expect(await storage.get('notes/hello.txt'), isNull);
  });

  test('SkeinStorageModule registers scoped ObjectStorage per app', () async {
    final dir1 = await Directory.systemTemp.createTemp('skein_s1_');
    final dir2 = await Directory.systemTemp.createTemp('skein_s2_');
    addTearDown(() async {
      await dir1.delete(recursive: true);
      await dir2.delete(recursive: true);
    });

    final app1 = SkeinApp(config: const SkeinConfig(instanceName: 's1'))
      ..use(SkeinStorageModule(storage: LocalDiskStorage(dir1)));
    app1.router.get('/save', (req) async {
      await req.container
          .get<ObjectStorage>()
          .put('id.txt', Uint8List.fromList('1'.codeUnits));
      return SkeinResponse.json({'ok': true});
    });

    final app2 = SkeinApp(config: const SkeinConfig(instanceName: 's2'))
      ..use(SkeinStorageModule(storage: LocalDiskStorage(dir2)));
    app2.router.get('/save', (req) async {
      await req.container
          .get<ObjectStorage>()
          .put('id.txt', Uint8List.fromList('2'.codeUnits));
      return SkeinResponse.json({'ok': true});
    });

    final c1 = await SkeinTestClient.start(app1);
    final c2 = await SkeinTestClient.start(app2);
    try {
      await c1.get('/save');
      await c2.get('/save');
      expect(await File('${dir1.path}/id.txt').readAsString(), '1');
      expect(await File('${dir2.path}/id.txt').readAsString(), '2');
    } finally {
      await c1.close();
      await c2.close();
    }
  });
}
