import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart' as pkg_ffi;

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

/// Optional Rust FFI bindings for `skein_hash_native`.
///
/// Always verifies ABI version 1 on load and provides safe fallback detection.
class NativeHashBindings {
  NativeHashBindings._(this._sha256, this._pbkdf2Sha256);

  final _Sha256Dart _sha256;
  final _Pbkdf2Sha256Dart _pbkdf2Sha256;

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
      final bindings = NativeHashBindings._(sha256Fn, pbkdf2Fn);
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
}
