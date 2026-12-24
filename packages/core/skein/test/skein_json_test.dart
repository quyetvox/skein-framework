import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:skein/skein.dart';
import 'package:test/test.dart';

class _OrderEvent {
  _OrderEvent(
      {required this.event, required this.orderId, required this.total});

  factory _OrderEvent.fromJson(Map<String, Object?> json) {
    final data = json['data'] as Map<String, Object?>;
    final order = data['order'] as Map<String, Object?>;
    return _OrderEvent(
      event: json['event'] as String,
      orderId: order['id'] as String,
      total: order['total'] as int,
    );
  }

  final String event;
  final String orderId;
  final int total;
}

void main() {
  final samplePayload = Uint8List.fromList(
    utf8.encode(
      jsonEncode({
        'event': 'order.paid',
        'data': {
          'order': {'id': 'ORD-999', 'total': 500000, 'internalNote': 'skip'},
          'huge_logs': List.generate(
            200,
            (i) => {'line': i, 'msg': 'verbose log message $i'},
          ),
        },
        'items': [
          {'id': 1, 'name': 'Widget', 'blob': 'ignored-1'},
          {'id': 2, 'name': 'Gadget', 'blob': 'ignored-2'},
        ],
      }),
    ),
  );

  group('SkeinJson', () {
    test('PL-1: lib/src/json has zero imports of dart:isolate', () {
      for (final entity
          in Directory('lib/src/json').listSync(recursive: true)) {
        if (entity is File && entity.path.endsWith('.dart')) {
          expect(entity.readAsStringSync().contains("import 'dart:isolate'"),
              isFalse);
        }
      }
    });

    test('pure-Dart fallback pick and decode match expected nested shape',
        () async {
      final client = SkeinJson(autoLoad: false);
      expect(client.isNative, isFalse);

      final picked = await client.pick(samplePayload, const {
        'event': true,
        'data': {
          'order': {'id': true, 'total': true},
        },
        'items': [
          {'id': true, 'name': true},
        ],
      });

      expect(picked, {
        'event': 'order.paid',
        'data': {
          'order': {'id': 'ORD-999', 'total': 500000},
        },
        'items': [
          {'id': 1, 'name': 'Widget'},
          {'id': 2, 'name': 'Gadget'},
        ],
      });

      final event = await client.decode(
        samplePayload,
        select: const {
          'event': true,
          'data': {
            'order': {'id': true, 'total': true},
          },
        },
        fromJson: _OrderEvent.fromJson,
      );
      expect(event.event, 'order.paid');
      expect(event.orderId, 'ORD-999');
      expect(event.total, 500000);
    });

    test('Rust async pick and decode match pure-Dart output', () async {
      final runtime = NativeRuntime.tryLoad();
      final bindings = NativeJsonBindings.tryLoad();
      if (runtime == null || bindings == null || !bindings.supportsAsync) {
        return;
      }
      runtime.init(maxQueue: 64, threadsOverride: 2);
      try {
        final nativeClient = SkeinJson(runtime: runtime, bindings: bindings);
        expect(nativeClient.isNative, isTrue);

        const select = <String, Object?>{
          'event': true,
          'data': {
            'order': {'id': true, 'total': true},
          },
          'items': [
            {'id': true, 'name': true},
          ],
        };

        final results = await Future.wait(
          List.generate(8, (_) => nativeClient.pick(samplePayload, select)),
        );
        for (final picked in results) {
          expect(picked, {
            'event': 'order.paid',
            'data': {
              'order': {'id': 'ORD-999', 'total': 500000},
            },
            'items': [
              {'id': 1, 'name': 'Widget'},
              {'id': 2, 'name': 'Gadget'},
            ],
          });
        }

        final event = await nativeClient.decode(
          samplePayload,
          select: const {
            'event': true,
            'data': {
              'order': {'id': true, 'total': true},
            },
          },
          fromJson: _OrderEvent.fromJson,
        );
        expect(event.event, 'order.paid');
        expect(event.orderId, 'ORD-999');
        expect(event.total, 500000);
      } finally {
        runtime.shutdown(drain: true);
      }
    });
  });
}
