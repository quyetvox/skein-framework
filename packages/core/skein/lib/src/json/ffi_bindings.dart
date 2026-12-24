import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:typed_data';

import 'package:ffi/ffi.dart' as pkg_ffi;

import '../errors.dart';
import '../native_lib.dart';
import '../native_runtime.dart';

const int _expectedAbiVersion = 1;

const int _statusOk = 0;
const int _statusErrInvalidParams = 1;
const int _statusErrInvalidJson = 2;
const int _statusErrInvalidSelect = 3;
const int _statusErrPayloadTooLarge = 4;
const int _statusErrPanic = 5;

final class _SkeinJsonResultStruct extends ffi.Struct {
  @ffi.Int32()
  external int status;

  external ffi.Pointer<ffi.Uint8> outPtr;

  @ffi.Size()
  external int outLen;
}

typedef _AbiVersionNative = ffi.Uint32 Function();
typedef _AbiVersionDart = int Function();

typedef _PickNative = _SkeinJsonResultStruct Function(
  ffi.Pointer<ffi.Uint8> inputPtr,
  ffi.Size inputLen,
  ffi.Pointer<ffi.Uint8> selectPtr,
  ffi.Size selectLen,
  ffi.Size maxBytes,
);
typedef _PickDart = _SkeinJsonResultStruct Function(
  ffi.Pointer<ffi.Uint8> inputPtr,
  int inputLen,
  ffi.Pointer<ffi.Uint8> selectPtr,
  int selectLen,
  int maxBytes,
);

typedef _JsonCallbackNative = ffi.Void Function(
  ffi.Uint64 handle,
  ffi.Int32 rtStatus,
);

typedef _PickAsyncNative = ffi.Int32 Function(
  ffi.Pointer<ffi.NativeFunction<SkeinRtSubmitNative>> submitFn,
  ffi.Pointer<ffi.Uint8> inputPtr,
  ffi.Size inputLen,
  ffi.Pointer<ffi.Uint8> selectPtr,
  ffi.Size selectLen,
  ffi.Size maxBytes,
  ffi.Pointer<_SkeinJsonResultStruct> outResultPtr,
  ffi.Uint64 deadlineMs,
  ffi.Uint64 handle,
  ffi.Pointer<ffi.NativeFunction<_JsonCallbackNative>> callback,
);
typedef _PickAsyncDart = int Function(
  ffi.Pointer<ffi.NativeFunction<SkeinRtSubmitNative>> submitFn,
  ffi.Pointer<ffi.Uint8> inputPtr,
  int inputLen,
  ffi.Pointer<ffi.Uint8> selectPtr,
  int selectLen,
  int maxBytes,
  ffi.Pointer<_SkeinJsonResultStruct> outResultPtr,
  int deadlineMs,
  int handle,
  ffi.Pointer<ffi.NativeFunction<_JsonCallbackNative>> callback,
);

typedef _FreeBufferNative = ffi.Void Function(
  ffi.Pointer<ffi.Uint8> data,
  ffi.Size len,
);
typedef _FreeBufferDart = void Function(
  ffi.Pointer<ffi.Uint8> data,
  int len,
);

final class _PendingJsonRequest {
  _PendingJsonRequest(this.completer, this.outResultPtr);

  final Completer<Uint8List> completer;
  final ffi.Pointer<_SkeinJsonResultStruct> outResultPtr;
}

/// Optional Rust FFI bindings for `skein_json_native`.
class NativeJsonBindings {
  NativeJsonBindings._(
    this._pick,
    this._pickAsync,
    this._free,
  );

  final _PickDart _pick;
  final _PickAsyncDart? _pickAsync;
  final _FreeBufferDart _free;

  int _nextHandle = 1;
  final Map<int, _PendingJsonRequest> _pending = {};
  ffi.NativeCallable<_JsonCallbackNative>? _asyncCallback;

  /// Whether the loaded native library supports async execution on
  /// `libskein_runtime`.
  bool get supportsAsync => _pickAsync != null;

  static final Map<String, NativeJsonBindings> _cache = {};

  /// Platform-specific shared library filename (bundled in `skein_runtime`).
  static String get libraryFileName =>
      NativeLibraryResolver.fileNameFor('skein_runtime');

  /// Attempts to resolve and load JSON projection symbols from `skein_runtime`,
  /// returning `null` if not found or ABI-incompatible.
  static NativeJsonBindings? tryLoad({
    String? libraryPath,
    String? nativeDir,
  }) {
    final fileName = libraryFileName;
    final resolved = NativeLibraryResolver.tryResolve(
      'skein_runtime',
      explicitPath: libraryPath,
      nativeDir: nativeDir,
      envOverrideKey: 'SKEIN_JSON_NATIVE_LIB',
      packageName: 'skein',
      devFallbacks: <String>[
        'native/target/release/$fileName',
        'packages/core/skein/native/target/release/$fileName',
        '../../core/skein/native/target/release/$fileName',
        '../../../packages/core/skein/native/target/release/$fileName',
      ],
    );
    if (resolved == null) return null;

    final cached = _cache[resolved];
    if (cached != null) return cached;

    try {
      final lib = ffi.DynamicLibrary.open(resolved);
      final abiFn = lib
          .lookup<ffi.NativeFunction<_AbiVersionNative>>(
              'skein_json_abi_version')
          .asFunction<_AbiVersionDart>();
      if (abiFn() != _expectedAbiVersion) {
        return null;
      }
      final pickFn = lib
          .lookup<ffi.NativeFunction<_PickNative>>('skein_json_pick')
          .asFunction<_PickDart>();
      final freeFn = lib
          .lookup<ffi.NativeFunction<_FreeBufferNative>>('skein_json_free')
          .asFunction<_FreeBufferDart>();
      _PickAsyncDart? pickAsyncFn;
      try {
        pickAsyncFn = lib
            .lookup<ffi.NativeFunction<_PickAsyncNative>>(
                'skein_json_pick_async')
            .asFunction<_PickAsyncDart>();
      } on Object {
        pickAsyncFn = null;
      }
      final bindings = NativeJsonBindings._(pickFn, pickAsyncFn, freeFn);
      _cache[resolved] = bindings;
      return bindings;
    } on Object {
      return null;
    }
  }

  /// Synchronously projects [input] JSON bytes using [selectJson] UTF-8 bytes.
  Uint8List pickBytes(
    Uint8List input,
    Uint8List selectJson, {
    int maxBytes = 0,
  }) {
    final inputPtr = pkg_ffi.malloc<ffi.Uint8>(input.length);
    final selectPtr = pkg_ffi.malloc<ffi.Uint8>(selectJson.length);
    try {
      inputPtr.asTypedList(input.length).setAll(0, input);
      selectPtr.asTypedList(selectJson.length).setAll(0, selectJson);
      final result = _pick(
        inputPtr,
        input.length,
        selectPtr,
        selectJson.length,
        maxBytes,
      );
      return _consumeResult(result);
    } finally {
      pkg_ffi.malloc.free(inputPtr);
      pkg_ffi.malloc.free(selectPtr);
    }
  }

  ffi.Pointer<ffi.NativeFunction<_JsonCallbackNative>> _ensureAsyncCallback() {
    var cb = _asyncCallback;
    if (cb == null) {
      cb = ffi.NativeCallable<_JsonCallbackNative>.listener(_onAsyncComplete);
      cb.keepIsolateAlive = false;
      _asyncCallback = cb;
    }
    return cb.nativeFunction;
  }

  void _syncKeepAlive() {
    final cb = _asyncCallback;
    if (cb != null) {
      cb.keepIsolateAlive = _pending.isNotEmpty;
    }
  }

  void _onAsyncComplete(int handle, int rtStatus) {
    final req = _pending.remove(handle);
    _syncKeepAlive();
    if (req == null) return;
    try {
      if (rtStatus != SkeinRuntimeStatus.ok) {
        req.completer.completeError(
          nativeRuntimeStatusToException(
            rtStatus,
            operation: 'skein_json_pick_async',
          ),
        );
        return;
      }
      req.completer.complete(_consumeResult(req.outResultPtr.ref));
    } catch (error, stackTrace) {
      req.completer.completeError(error, stackTrace);
    } finally {
      pkg_ffi.calloc.free(req.outResultPtr);
    }
  }

  /// Projects [input] JSON bytes asynchronously on Core's shared
  /// [NativeRuntime] thread pool without blocking the calling Dart isolate.
  Future<Uint8List> pickBytesAsync(
    Uint8List input,
    Uint8List selectJson, {
    required NativeRuntime runtime,
    int maxBytes = 0,
    Duration? timeout,
  }) {
    final asyncFn = _pickAsync;
    if (asyncFn == null) {
      throw StateError(
        'Loaded skein_json_native library does not export '
        'skein_json_pick_async. Rebuild the native library.',
      );
    }
    final deadlineMs = timeout != null
        ? DateTime.now().millisecondsSinceEpoch + timeout.inMilliseconds
        : 0;
    final inputPtr = pkg_ffi.malloc<ffi.Uint8>(input.length);
    final selectPtr = pkg_ffi.malloc<ffi.Uint8>(selectJson.length);
    final outResultPtr = pkg_ffi.calloc<_SkeinJsonResultStruct>();
    final handle = _nextHandle++;
    final completer = Completer<Uint8List>();
    _pending[handle] = _PendingJsonRequest(completer, outResultPtr);

    try {
      inputPtr.asTypedList(input.length).setAll(0, input);
      selectPtr.asTypedList(selectJson.length).setAll(0, selectJson);
      final rtStatus = asyncFn(
        runtime.submitPointer,
        inputPtr,
        input.length,
        selectPtr,
        selectJson.length,
        maxBytes,
        outResultPtr,
        deadlineMs,
        handle,
        _ensureAsyncCallback(),
      );
      if (rtStatus != SkeinRuntimeStatus.ok) {
        _pending.remove(handle);
        _syncKeepAlive();
        pkg_ffi.calloc.free(outResultPtr);
        throw nativeRuntimeStatusToException(
          rtStatus,
          operation: 'skein_json_pick_async',
        );
      }
      _syncKeepAlive();
    } catch (_) {
      final removed = _pending.remove(handle);
      _syncKeepAlive();
      if (removed != null) {
        pkg_ffi.calloc.free(outResultPtr);
      }
      rethrow;
    } finally {
      // Rust copied input and select bytes synchronously before returning.
      pkg_ffi.malloc.free(inputPtr);
      pkg_ffi.malloc.free(selectPtr);
    }

    return completer.future;
  }

  Uint8List _consumeResult(_SkeinJsonResultStruct result) {
    try {
      if (result.status == _statusOk) {
        if (result.outPtr == ffi.nullptr || result.outLen == 0) {
          return Uint8List(0);
        }
        return Uint8List.fromList(result.outPtr.asTypedList(result.outLen));
      }
      _throwJsonError(result.status);
    } finally {
      if (result.outPtr != ffi.nullptr && result.outLen > 0) {
        _free(result.outPtr, result.outLen);
      }
    }
  }

  Never _throwJsonError(int status) {
    switch (status) {
      case _statusErrPayloadTooLarge:
        throw const PayloadTooLargeException(0);
      case _statusErrInvalidJson:
        throw const FormatException('Invalid JSON payload.');
      case _statusErrInvalidSelect:
        throw ArgumentError('Invalid skein_json select specification.');
      case _statusErrInvalidParams:
        throw ArgumentError('Invalid skein_json input parameters.');
      case _statusErrPanic:
        throw StateError('skein_json native processor panicked.');
      default:
        throw StateError('skein_json failed with status $status.');
    }
  }
}
