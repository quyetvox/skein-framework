import 'dart:convert';
import 'dart:typed_data';

import '../errors.dart';
import '../native_runtime.dart';
import 'ffi_bindings.dart';

/// Idiomatic Dart API for streaming JSON field projection and decoding.
///
/// Uses Rust `serde_json` (`IgnoredAny` zero-allocation skipping) asynchronously
/// on Core's shared [NativeRuntime] thread pool when available, and falls back
/// cleanly to `dart:convert` when the native library is absent.
class SkeinJson {
  /// Creates a [SkeinJson] helper with an optional [runtime] and [bindings].
  ///
  /// When [runtime] is provided and initialized, calls run off the main Dart
  /// isolate via `libskein_runtime`.
  SkeinJson({
    this.runtime,
    this.maxBytes = 0,
    NativeJsonBindings? bindings,
    bool autoLoad = true,
  }) : _bindings = bindings ?? (autoLoad ? NativeJsonBindings.tryLoad() : null);

  /// Optional shared native thread pool (`app.nativeRuntime`).
  final NativeRuntime? runtime;

  /// Optional maximum allowed raw JSON payload size in bytes (`0` = unlimited).
  final int maxBytes;

  final NativeJsonBindings? _bindings;

  /// Whether the Rust native backend is loaded.
  bool get isNative => _bindings != null;

  /// Extracts only the fields matched by [select] from [rawBytes] and returns
  /// a standard nested `Map<String, Object?>` (same shape as `jsonDecode`).
  ///
  /// Example:
  /// ```dart
  /// final data = await skeinJson.pick(rawBytes, const {
  ///   'event': true,
  ///   'data': {
  ///     'order': {'id': true, 'total': true},
  ///   },
  /// });
  /// final orderId = (data['data'] as Map)['order']['id'];
  /// ```
  Future<Map<String, Object?>> pick(
    Uint8List rawBytes,
    Map<String, Object?> select, {
    Duration? timeout,
  }) async {
    final result = await _project(rawBytes, select, timeout: timeout);
    if (result is Map<String, Object?>) {
      return result;
    }
    return const <String, Object?>{};
  }

  /// Projects [rawBytes] with optional [select] in Rust, decodes only the
  /// compact result into a `Map<String, Object?>`, and passes it to [fromJson].
  ///
  /// Example:
  /// ```dart
  /// final order = await skeinJson.decode(
  ///   rawBytes,
  ///   select: const {
  ///     'event': true,
  ///     'data': {'order': {'id': true, 'total': true}},
  ///   },
  ///   fromJson: OrderEvent.fromJson,
  /// );
  /// ```
  Future<T> decode<T>(
    Uint8List rawBytes, {
    Map<String, Object?>? select,
    required T Function(Map<String, Object?> json) fromJson,
    Duration? timeout,
  }) async {
    if (select == null) {
      if (maxBytes > 0 && rawBytes.length > maxBytes) {
        throw PayloadTooLargeException(maxBytes);
      }
      final full = jsonDecode(utf8.decode(rawBytes));
      if (full is! Map<String, Object?>) {
        throw const FormatException('Expected top-level JSON object.');
      }
      return fromJson(full);
    }

    final projected = await pick(rawBytes, select, timeout: timeout);
    return fromJson(projected);
  }

  Future<Object?> _project(
    Uint8List rawBytes,
    Map<String, Object?> select, {
    Duration? timeout,
  }) async {
    final bindings = _bindings;
    final rt = runtime;
    if (bindings != null) {
      final selectBytes = Uint8List.fromList(utf8.encode(jsonEncode(select)));
      final Uint8List outBytes;
      if (rt != null && rt.isInitialized && bindings.supportsAsync) {
        outBytes = await bindings.pickBytesAsync(
          rawBytes,
          selectBytes,
          runtime: rt,
          maxBytes: maxBytes,
          timeout: timeout,
        );
      } else {
        outBytes = bindings.pickBytes(
          rawBytes,
          selectBytes,
          maxBytes: maxBytes,
        );
      }
      return jsonDecode(utf8.decode(outBytes));
    }

    // Pure-Dart fallback when native library is not built/available.
    if (maxBytes > 0 && rawBytes.length > maxBytes) {
      throw PayloadTooLargeException(maxBytes);
    }
    final decoded = jsonDecode(utf8.decode(rawBytes));
    return _projectDart(decoded, select);
  }

  static Object? _projectDart(Object? value, Object? select) {
    if (select == true) return value;
    if (select is Map<String, Object?>) {
      if (value is! Map<String, Object?>) return null;
      final out = <String, Object?>{};
      for (final entry in select.entries) {
        if (entry.value == false) continue;
        if (value.containsKey(entry.key)) {
          out[entry.key] = _projectDart(value[entry.key], entry.value);
        }
      }
      return out;
    }
    if (select is List && select.length == 1) {
      if (value is! List) return null;
      return [for (final item in value) _projectDart(item, select[0])];
    }
    throw ArgumentError('Invalid skein_json select specification.');
  }
}
