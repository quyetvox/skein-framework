import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:skein/skein.dart';

import 'event.dart';

/// Security and streaming bounds for SSE responses.
class SseConfig {
  /// Creates an [SseConfig].
  SseConfig({
    this.keepAliveInterval = const Duration(seconds: 15),
    this.maxEvents,
    this.maxEventBytes = 64 * 1024,
  }) {
    if (keepAliveInterval != null && keepAliveInterval! <= Duration.zero) {
      throw ArgumentError.value(
        keepAliveInterval,
        'keepAliveInterval',
        'Must be null or positive.',
      );
    }
    if (maxEvents != null && maxEvents! <= 0) {
      throw ArgumentError.value(
        maxEvents,
        'maxEvents',
        'Must be null or greater than 0.',
      );
    }
    if (maxEventBytes <= 0) {
      throw ArgumentError.value(
        maxEventBytes,
        'maxEventBytes',
        'Must be greater than 0.',
      );
    }
  }

  /// Interval for emitting `: keep-alive\n\n` comment frames when idle.
  final Duration? keepAliveInterval;

  /// Optional maximum number of events emitted on a single stream.
  final int? maxEvents;

  /// Maximum encoded UTF-8 byte size allowed for a single event.
  final int maxEventBytes;
}

/// Builds a streaming [SkeinResponse] with `text/event-stream` headers,
/// keep-alive comments, bounded event size/count, and cooperative
/// [CancellationToken] cleanup.
SkeinResponse sseResponse(
  Stream<SseEvent> events, {
  SseConfig? config,
  CancellationToken? cancellationToken,
  Map<String, String>? headers,
}) {
  final effective = config ?? SseConfig();
  final keepAliveBytes = utf8.encode(': keep-alive\n\n');

  late final StreamController<List<int>> controller;
  StreamSubscription<SseEvent>? sub;
  Timer? keepAliveTimer;
  void Function()? cancelUnsub;
  var emitted = 0;

  void cleanup() {
    keepAliveTimer?.cancel();
    keepAliveTimer = null;
    cancelUnsub?.call();
    cancelUnsub = null;
    final currentSub = sub;
    sub = null;
    if (currentSub != null) {
      unawaited(currentSub.cancel());
    }
  }

  void closeStream() {
    cleanup();
    if (!controller.isClosed) {
      unawaited(controller.close());
    }
  }

  controller = StreamController<List<int>>(
    onListen: () {
      if (cancellationToken != null && cancellationToken.isCancelled) {
        closeStream();
        return;
      }

      if (cancellationToken != null) {
        cancelUnsub = cancellationToken.onCancel((_) => closeStream());
      }

      final interval = effective.keepAliveInterval;
      if (interval != null) {
        keepAliveTimer = Timer.periodic(interval, (_) {
          if (!controller.isClosed) {
            controller.add(keepAliveBytes);
          }
        });
      }

      sub = events.listen(
        (event) {
          if (controller.isClosed) {
            return;
          }
          final bytes = event.encodeBytes();
          if (bytes.length > effective.maxEventBytes) {
            controller.addError(
              StateError(
                'SSE event exceeded maxEventBytes (${effective.maxEventBytes}).',
              ),
            );
            closeStream();
            return;
          }
          controller.add(bytes);
          emitted++;
          if (effective.maxEvents != null && emitted >= effective.maxEvents!) {
            closeStream();
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          if (!controller.isClosed) {
            controller.addError(error, stackTrace);
          }
          closeStream();
        },
        onDone: closeStream,
        cancelOnError: true,
      );
    },
    onPause: () => sub?.pause(),
    onResume: () => sub?.resume(),
    onCancel: cleanup,
  );

  return SkeinResponse.stream(
    controller.stream,
    statusCode: HttpStatus.ok,
    headers: {
      HttpHeaders.contentTypeHeader: 'text/event-stream; charset=utf-8',
      HttpHeaders.cacheControlHeader: 'no-cache, no-transform',
      'x-accel-buffering': 'no',
      ...?headers,
    },
  );
}
