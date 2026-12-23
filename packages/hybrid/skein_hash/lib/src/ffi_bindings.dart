import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart' as pkg_ffi;
import 'package:skein/skein.dart';

const int _expectedAbiVersion = 1;
const int _statusOk = 0;

typedef _AbiVersionNative = ffi.Uint32 Function();
typedef _AbiVersionDart = int Function();

typedef _Sha256Native = ffi.Int32 Function(
  ffi.Pointer<ffi.Uint8> inPtr,
  ffi.Size inLen,
  ffi.Pointer<ffi.Uint8> outPtr,
);
typedef _Sha256Dart = int Function(
  ffi.Pointer<ffi.Uint8> inPtr,
  int inLen,
  ffi.Pointer<ffi.Uint8> outPtr,
);

typedef _Pbkdf2Sha256Native = ffi.Int32 Function(
  ffi.Pointer<ffi.Uint8> pwPtr,
  ffi.Size pwLen,
  ffi.Pointer<ffi.Uint8> saltPtr,
  ffi.Size saltLen,
  ffi.Uint32 iterations,
  ffi.Pointer<ffi.Uint8> outPtr,
  ffi.Size outLen,
);
typedef _Pbkdf2Sha256Dart = int Function(
  ffi.Pointer<ffi.Uint8> pwPtr,
  int pwLen,
  ffi.Pointer<ffi.Uint8> saltPtr,
  int saltLen,
  int iterations,
  ffi.Pointer<ffi.Uint8> outPtr,
  int outLen,
);

typedef _HashCallbackNative = ffi.Void Function(
  ffi.Uint64 handle,
  ffi.Int32 status,
);

typedef _Pbkdf2Sha256AsyncNative = ffi.Int32 Function(
  ffi.Pointer<ffi.NativeFunction<SkeinRtSubmitNative>> submitFn,
  ffi.Pointer<ffi.Uint8> pwPtr,
  ffi.Size pwLen,
  ffi.Pointer<ffi.Uint8> saltPtr,
  ffi.Size saltLen,
  ffi.Uint32 iterations,
  ffi.Pointer<ffi.Uint8> outPtr,
  ffi.Size outLen,
  ffi.Uint64 deadlineMs,
  ffi.Uint64 handle,
  ffi.Pointer<ffi.NativeFunction<_HashCallbackNative>> callback,
);
typedef _Pbkdf2Sha256AsyncDart = int Function(
  ffi.Pointer<ffi.NativeFunction<SkeinRtSubmitNative>> submitFn,
  ffi.Pointer<ffi.Uint8> pwPtr,
  int pwLen,
  ffi.Pointer<ffi.Uint8> saltPtr,
  int saltLen,
  int iterations,
  ffi.Pointer<ffi.Uint8> outPtr,
  int outLen,
  int deadlineMs,
  int handle,
  ffi.Pointer<ffi.NativeFunction<_HashCallbackNative>> callback,
);

final class _PendingHashRequest {
  _PendingHashRequest(this.completer, this.outPtr, this.dkLen);

  final Completer<Uint8List> completer;
  final ffi.Pointer<ffi.Uint8> outPtr;
  final int dkLen;
}

/// Optional Rust FFI bindings for `skein_hash_native`.
///
/// Always verifies ABI version 1 on load and provides safe fallback detection.
class NativeHashBindings {
  NativeHashBindings._(
    this._sha256,
    this._pbkdf2Sha256,
    this._pbkdf2Sha256Async,
  );

  final _Sha256Dart _sha256;
  final _Pbkdf2Sha256Dart _pbkdf2Sha256;
  final _Pbkdf2Sha256AsyncDart? _pbkdf2Sha256Async;

  int _nextHandle = 1;
  final Map<int, _PendingHashRequest> _pending = {};
  ffi.NativeCallable<_HashCallbackNative>? _asyncCallback;

  /// Whether the loaded native library supports async execution via
  /// `libskein_runtime`.
  bool get supportsAsync => _pbkdf2Sha256Async != null;

  static final Map<String, NativeHashBindings> _cache = {};

  /// Platform-specific shared library filename for `skein_hash_native`.
  static String get libraryFileName {
    if (Platform.isMacOS) return 'libskein_hash_native.dylib';
    if (Platform.isWindows) return 'skein_hash_native.dll';
    return 'libskein_hash_native.so';
  }

  /// Attempts to resolve and load the native library, returning `null` if not
  /// found or ABI-incompatible (so callers can fall back to Pure Dart).
  static NativeHashBindings? tryLoad({String? libraryPath}) {
    final resolved = _resolvePath(libraryPath);
    if (resolved == null) return null;

    final cached = _cache[resolved];
    if (cached != null) return cached;

    try {
      final lib = ffi.DynamicLibrary.open(resolved);
      final abiFn = lib
          .lookup<ffi.NativeFunction<_AbiVersionNative>>(
              'skein_hash_abi_version')
          .asFunction<_AbiVersionDart>();
      if (abiFn() != _expectedAbiVersion) {
        return null;
      }
      final sha256Fn = lib
          .lookup<ffi.NativeFunction<_Sha256Native>>('skein_hash_sha256')
          .asFunction<_Sha256Dart>();
      final pbkdf2Fn = lib
          .lookup<ffi.NativeFunction<_Pbkdf2Sha256Native>>(
              'skein_hash_pbkdf2_sha256')
          .asFunction<_Pbkdf2Sha256Dart>();
      _Pbkdf2Sha256AsyncDart? pbkdf2AsyncFn;
      try {
        pbkdf2AsyncFn = lib
            .lookup<ffi.NativeFunction<_Pbkdf2Sha256AsyncNative>>(
                'skein_hash_pbkdf2_sha256_async')
            .asFunction<_Pbkdf2Sha256AsyncDart>();
      } on Object {
        pbkdf2AsyncFn = null;
      }
      final bindings = NativeHashBindings._(sha256Fn, pbkdf2Fn, pbkdf2AsyncFn);
      _cache[resolved] = bindings;
      return bindings;
    } on Object {
      return null;
    }
  }

  static String? _resolvePath(String? explicitPath) {
    if (explicitPath != null && explicitPath.isNotEmpty) {
      final file = File(explicitPath);
      return file.existsSync() ? file.absolute.path : null;
    }
    final candidates = <String>[
      if ((Platform.environment['SKEIN_HASH_NATIVE_LIB'] ?? '').isNotEmpty)
        Platform.environment['SKEIN_HASH_NATIVE_LIB']!,
      'native/$libraryFileName',
      'native/target/release/$libraryFileName',
      'packages/hybrid/skein_hash/native/target/release/$libraryFileName',
      '../../packages/hybrid/skein_hash/native/target/release/$libraryFileName',
      '../../../packages/hybrid/skein_hash/native/target/release/$libraryFileName',
    ];
    for (final path in candidates) {
      if (File(path).existsSync()) {
        return File(path).absolute.path;
      }
    }
    return null;
  }

  /// Computes a 32-byte SHA-256 digest via Rust FFI.
  Uint8List sha256(Uint8List input) {
    final inPtr =
        input.isEmpty ? ffi.nullptr : pkg_ffi.calloc<ffi.Uint8>(input.length);
    final outPtr = pkg_ffi.calloc<ffi.Uint8>(32);
    try {
      if (input.isNotEmpty) {
        inPtr.asTypedList(input.length).setAll(0, input);
      }
      final status = _sha256(inPtr, input.length, outPtr);
      if (status != _statusOk) {
        throw StateError('skein_hash_sha256 failed with status $status');
      }
      return Uint8List.fromList(outPtr.asTypedList(32));
    } finally {
      if (input.isNotEmpty) {
        pkg_ffi.calloc.free(inPtr);
      }
      pkg_ffi.calloc.free(outPtr);
    }
  }

  /// Computes PBKDF2-HMAC-SHA256 via Rust FFI producing [dkLen] bytes.
  Uint8List pbkdf2Sha256({
    required Uint8List password,
    required Uint8List salt,
    required int iterations,
    int dkLen = 32,
  }) {
    final pwPtr = password.isEmpty
        ? ffi.nullptr
        : pkg_ffi.calloc<ffi.Uint8>(password.length);
    final saltPtr =
        salt.isEmpty ? ffi.nullptr : pkg_ffi.calloc<ffi.Uint8>(salt.length);
    final outPtr = pkg_ffi.calloc<ffi.Uint8>(dkLen);
    try {
      if (password.isNotEmpty) {
        pwPtr.asTypedList(password.length).setAll(0, password);
      }
      if (salt.isNotEmpty) {
        saltPtr.asTypedList(salt.length).setAll(0, salt);
      }
      final status = _pbkdf2Sha256(
        pwPtr,
        password.length,
        saltPtr,
        salt.length,
        iterations,
        outPtr,
        dkLen,
      );
      if (status != _statusOk) {
        throw StateError('skein_hash_pbkdf2_sha256 failed with status $status');
      }
      return Uint8List.fromList(outPtr.asTypedList(dkLen));
    } finally {
      if (password.isNotEmpty) {
        pkg_ffi.calloc.free(pwPtr);
      }
      if (salt.isNotEmpty) {
        pkg_ffi.calloc.free(saltPtr);
      }
      pkg_ffi.calloc.free(outPtr);
    }
  }

  ffi.Pointer<ffi.NativeFunction<_HashCallbackNative>> _ensureAsyncCallback() {
    var cb = _asyncCallback;
    if (cb == null) {
      cb = ffi.NativeCallable<_HashCallbackNative>.listener(_onAsyncComplete);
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

  void _onAsyncComplete(int handle, int status) {
    final req = _pending.remove(handle);
    _syncKeepAlive();
    if (req == null) return;
    try {
      if (status != _statusOk) {
        req.completer.completeError(
          nativeRuntimeStatusToException(
            status,
            operation: 'skein_hash_pbkdf2_sha256_async',
          ),
        );
        return;
      }
      req.completer.complete(Uint8List.fromList(req.outPtr.asTypedList(req.dkLen)));
    } finally {
      pkg_ffi.calloc.free(req.outPtr);
    }
  }

  /// Computes PBKDF2-HMAC-SHA256 asynchronously on Core's shared
  /// [NativeRuntime] thread pool without blocking the calling Dart isolate.
  ///
  /// Throws [NativeRuntimeOverloaded] (HTTP 503) when the bounded queue is full
  /// or [NativeRuntimeTimeout] (HTTP 504) if [timeout] expires before starting.
  Future<Uint8List> pbkdf2Sha256Async({
    required NativeRuntime runtime,
    required Uint8List password,
    required Uint8List salt,
    required int iterations,
    int dkLen = 32,
    Duration? timeout,
  }) {
    final asyncFn = _pbkdf2Sha256Async;
    if (asyncFn == null) {
      throw StateError(
        'Loaded skein_hash_native library does not export '
        'skein_hash_pbkdf2_sha256_async. Rebuild the native library.',
      );
    }
    final deadlineMs = timeout != null
        ? DateTime.now().millisecondsSinceEpoch + timeout.inMilliseconds
        : 0;
    final pwPtr = password.isEmpty
        ? ffi.nullptr
        : pkg_ffi.calloc<ffi.Uint8>(password.length);
    final saltPtr =
        salt.isEmpty ? ffi.nullptr : pkg_ffi.calloc<ffi.Uint8>(salt.length);
    final outPtr = pkg_ffi.calloc<ffi.Uint8>(dkLen);
    final handle = _nextHandle++;
    final completer = Completer<Uint8List>();
    _pending[handle] = _PendingHashRequest(completer, outPtr, dkLen);

    try {
      if (password.isNotEmpty) {
        pwPtr.asTypedList(password.length).setAll(0, password);
      }
      if (salt.isNotEmpty) {
        saltPtr.asTypedList(salt.length).setAll(0, salt);
      }
      final status = asyncFn(
        runtime.submitPointer,
        pwPtr,
        password.length,
        saltPtr,
        salt.length,
        iterations,
        outPtr,
        dkLen,
        deadlineMs,
        handle,
        _ensureAsyncCallback(),
      );
      if (status != _statusOk) {
        _pending.remove(handle);
        _syncKeepAlive();
        pkg_ffi.calloc.free(outPtr);
        throw nativeRuntimeStatusToException(
          status,
          operation: 'skein_hash_pbkdf2_sha256_async',
        );
      }
      _syncKeepAlive();
    } catch (_) {
      final removed = _pending.remove(handle);
      _syncKeepAlive();
      if (removed != null) {
        pkg_ffi.calloc.free(outPtr);
      }
      rethrow;
    } finally {
      // Rust copied password and salt synchronously before returning.
      if (password.isNotEmpty) {
        pkg_ffi.calloc.free(pwPtr);
      }
      if (salt.isNotEmpty) {
        pkg_ffi.calloc.free(saltPtr);
      }
    }

    return completer.future;
  }
}
