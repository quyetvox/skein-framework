import 'dart:convert';
import 'dart:typed_data';

import 'package:skein/skein.dart';
import 'package:skein_doc/skein_doc.dart';
import 'package:test/test.dart';

void main() {
  group('skein_doc', () {
    late NativeRuntime runtime;
    late SkeinDoc doc;

    setUpAll(() {
      final rt = NativeRuntime.tryLoad();
      if (rt == null) {
        fail('libskein_runtime not found; run dart run tool/build_native.dart');
      }
      rt.init(maxQueue: 64);
      runtime = rt;
      doc = SkeinDoc(runtime: runtime);
    });

    tearDownAll(() {
      runtime.shutdown(drain: true);
    });

    test('loads native library automatically', () {
      expect(doc.isNativeAvailable, isTrue);
    });

    test('parses CSV with header asynchronously on libskein_runtime', () async {
      final csvBytes = Uint8List.fromList(
        utf8.encode('name,role,city\nAlice,admin,HCM\nBob,user,Hanoi\n'),
      );
      final rows = await doc.parseCsv(csvBytes);
      expect(rows, hasLength(2));
      expect(rows[0], {'name': 'Alice', 'role': 'admin', 'city': 'HCM'});
      expect(rows[1], {'name': 'Bob', 'role': 'user', 'city': 'Hanoi'});
    });

    test('parses CSV without header and custom delimiter', () async {
      final csvBytes = Uint8List.fromList(utf8.encode('a;b;c\n1;2;3\n'));
      final rows = await doc.parseCsv(
        csvBytes,
        delimiter: ';',
        hasHeader: false,
      );
      expect(rows, [
        ['a', 'b', 'c'],
        ['1', '2', '3'],
      ]);
    });

    test('rejects invalid Excel and PDF payloads cleanly', () async {
      final bad = Uint8List.fromList(utf8.encode('not a real binary doc'));
      await expectLater(doc.parseExcel(bad), throwsA(isA<FormatException>()));
      await expectLater(
        doc.extractPdfText(bad),
        throwsA(isA<FormatException>()),
      );
    });

    test('enforces maxBytes limit', () async {
      final limited = SkeinDoc(runtime: runtime, maxBytes: 8);
      final csvBytes = Uint8List.fromList(utf8.encode('a,b,c,d,e,f,g,h\n1,2'));
      await expectLater(
        limited.parseCsv(csvBytes),
        throwsA(isA<PayloadTooLargeException>()),
      );
    });
  });
}
