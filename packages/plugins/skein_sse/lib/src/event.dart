import 'dart:convert';

/// An immutable Server-Sent Events (SSE) frame following the WHATWG EventSource
/// wire format.
class SseEvent {
  /// Creates an [SseEvent].
  ///
  /// Throws [ArgumentError] if [event] or [id] contains CR/LF characters or if
  /// [retry] is negative.
  SseEvent({
    required this.data,
    this.event,
    this.id,
    this.retry,
  }) {
    if (event != null && _containsLineBreak(event!)) {
      throw ArgumentError.value(
        event,
        'event',
        'SSE event name must not contain CR or LF characters.',
      );
    }
    if (id != null && (_containsLineBreak(id!) || id!.contains('\x00'))) {
      throw ArgumentError.value(
        id,
        'id',
        'SSE event id must not contain CR, LF, or NUL characters.',
      );
    }
    if (retry != null && retry! < Duration.zero) {
      throw ArgumentError.value(
        retry,
        'retry',
        'SSE retry duration must not be negative.',
      );
    }
  }

  /// Creates a JSON-encoded [SseEvent].
  factory SseEvent.json(
    Object? value, {
    String? event,
    String? id,
    Duration? retry,
  }) {
    return SseEvent(
      data: jsonEncode(value),
      event: event,
      id: id,
      retry: retry,
    );
  }

  /// Event payload. Multi-line strings are safely split into multiple `data:`
  /// lines so clients reconstruct the exact payload without frame injection.
  final String data;

  /// Optional event type (`event:`).
  final String? event;

  /// Optional event identifier (`id:`).
  final String? id;

  /// Optional reconnection time hint (`retry:` in milliseconds).
  final Duration? retry;

  /// Encodes this event into SSE wire format terminated by `\n\n`.
  String encode() {
    final buf = StringBuffer();
    if (id != null) {
      buf.writeln('id: $id');
    }
    if (event != null) {
      buf.writeln('event: $event');
    }
    if (retry != null) {
      buf.writeln('retry: ${retry!.inMilliseconds}');
    }
    final normalized = data.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    for (final line in normalized.split('\n')) {
      buf.writeln('data: $line');
    }
    buf.write('\n');
    return buf.toString();
  }

  /// Encodes this event as UTF-8 bytes.
  List<int> encodeBytes() => utf8.encode(encode());

  static bool _containsLineBreak(String value) =>
      value.contains('\n') || value.contains('\r');
}
