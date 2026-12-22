part of 'worker.dart';

// Internal wire tags (SendPort-safe primitives).
const String _msgReady = 'ready';
const String _msgInitError = 'init_error';
const String _msgResult = 'result';
const String _msgError = 'error';
const String _msgRun = 'run';
const String _msgShutdown = 'shutdown';

// Zone marker set inside every worker isolate to forbid nested Worker.run().
const Symbol _inWorkerZoneKey = #skein_worker_in_isolate;

String _validateTopLevelOrStatic(Function fn, {String paramName = 'task'}) {
  final desc = fn.toString();
  if (!desc.endsWith(': static.')) {
    throw ArgumentError.value(
      fn,
      paramName,
      'Worker function must be a top-level or static function; closures and '
      'instance method tear-offs are rejected because they can capture state '
      'that cannot safely cross isolates.',
    );
  }
  const marker = "from Function '";
  final start = desc.indexOf(marker);
  if (start != -1) {
    final nameStart = start + marker.length;
    final end = desc.indexOf("': static.", nameStart);
    if (end > nameStart) {
      return desc.substring(nameStart, end);
    }
  }
  return 'static_fn';
}

int _estimatePayloadBytes(Object? value) {
  if (value is TypedData) {
    return value.lengthInBytes;
  }
  if (value is String) {
    return value.length * 2;
  }
  if (value is Map) {
    var total = 0;
    for (final entry in value.entries) {
      total += _estimatePayloadBytes(entry.key);
      total += _estimatePayloadBytes(entry.value);
    }
    return total;
  }
  if (value is List) {
    var total = 0;
    for (final item in value) {
      total += _estimatePayloadBytes(item);
    }
    return total;
  }
  return 0;
}

Object? _packForIsolate(Object? value) {
  if (value is Uint8List) {
    return TransferableTypedData.fromList([value]);
  }
  if (value is Map<String, Object?>) {
    var changed = false;
    final out = <String, Object?>{};
    for (final entry in value.entries) {
      final packed = _packForIsolate(entry.value);
      if (!identical(packed, entry.value)) {
        changed = true;
      }
      out[entry.key] = packed;
    }
    return changed ? out : value;
  }
  if (value is List<Object?>) {
    var changed = false;
    final out = <Object?>[];
    for (final item in value) {
      final packed = _packForIsolate(item);
      if (!identical(packed, item)) {
        changed = true;
      }
      out.add(packed);
    }
    return changed ? out : value;
  }
  return value;
}

Object? _unpackFromIsolate(Object? value) {
  if (value is TransferableTypedData) {
    return value.materialize().asUint8List();
  }
  if (value is Map) {
    var changed = false;
    final out = <String, Object?>{};
    for (final entry in value.entries) {
      final unpacked = _unpackFromIsolate(entry.value);
      if (!identical(unpacked, entry.value)) {
        changed = true;
      }
      out[entry.key.toString()] = unpacked;
    }
    return changed ? out : value;
  }
  if (value is List) {
    var changed = false;
    final out = <Object?>[];
    for (final item in value) {
      final unpacked = _unpackFromIsolate(item);
      if (!identical(unpacked, item)) {
        changed = true;
      }
      out.add(unpacked);
    }
    return changed ? out : value;
  }
  return value;
}

Future<void> _workerIsolateMain(List<Object?> initMessage) async {
  final replyPort = initMessage[0] as SendPort;
  final hooks = initMessage[1] as List<Object?>;
  final commandPort = ReceivePort();

  await runZoned(
    () async {
      try {
        for (final rawHook in hooks) {
          final pair = rawHook as List<Object?>;
          final fn = pair[0] as WorkerInitializer;
          await fn(pair[1]);
        }
      } catch (error) {
        replyPort.send(<Object?>[_msgInitError, error.toString()]);
        commandPort.close();
        return;
      }

      replyPort.send(<Object?>[_msgReady, commandPort.sendPort]);

      await for (final dynamic raw in commandPort) {
        if (raw is! List || raw.isEmpty) {
          continue;
        }
        final tag = raw[0] as String;
        if (tag == _msgShutdown) {
          commandPort.close();
          break;
        }
        if (tag == _msgRun) {
          final taskId = raw[1] as int;
          final taskFn = raw[2] as Function;
          final input = _unpackFromIsolate(raw[3]);
          try {
            final dynamic result = await (taskFn as dynamic)(input);
            replyPort.send(
              <Object?>[_msgResult, taskId, _packForIsolate(result)],
            );
          } catch (error) {
            replyPort.send(<Object?>[
              _msgError,
              taskId,
              error.runtimeType.toString(),
              error.toString(),
            ]);
          }
        }
      }
    },
    zoneValues: const <Object, Object>{_inWorkerZoneKey: true},
  );
}
