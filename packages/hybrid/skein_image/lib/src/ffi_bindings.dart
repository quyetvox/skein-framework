import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart' as pkg_ffi;
import 'package:skein/skein.dart';

import 'format.dart';

// Fixed C ABI error codes (matching packages/skein_image/native/src/lib.rs).
const int _statusOk = 0;
const int _statusErrUnsupportedFormat = 1;
const int _statusErrDisallowedFormat = 2;
const int _statusErrEmptyInput = 3;
const int _statusErrCorruptHeader = 4;
const int _statusErrZeroDimensions = 5;
const int _statusErrMaxPixelsExceeded = 6;
const int _statusErrDecodeFailed = 7;
const int _statusErrInvalidParams = 8;
const int _statusErrTargetTooLarge = 9;
const int _statusErrPayloadTooLarge = 10;
const int _statusErrAbiMismatch = 11;
const int _statusErrFileIo = 12;
const int _statusErrEncodeFailed = 13;
const int _statusErrResizeFailed = 14;
const int _statusErrPanic = 15;

const int _flagFlipHorizontal = 1 << 0;
const int _flagFlipVertical = 1 << 1;
const int _flagGrayscale = 1 << 2;
const int _flagAllowKeepDimensions = 1 << 3;

final class _SkeinResizeParamsStruct extends ffi.Struct {
  @ffi.Uint32()
  external int abiVersion;

  @ffi.Uint32()
  external int targetWidth;

  @ffi.Uint32()
  external int targetHeight;

  @ffi.Uint32()
  external int maxTargetWidth;

  @ffi.Uint32()
  external int maxTargetHeight;

  @ffi.Uint64()
  external int maxPixels;

  @ffi.Uint32()
  external int allowedInputFormats;

  @ffi.Uint32()
  external int outputFormat;

  @ffi.Uint8()
  external int quality;

  @ffi.Uint8()
  external int fitMode;

  @ffi.Uint8()
  external int filter;

  @ffi.Uint8()
  external int withoutEnlargement;

  @ffi.Uint16()
  external int rotateDegrees;

  @ffi.Uint8()
  external int flags;

  @ffi.Uint8()
  external int stripMetadata;

  @ffi.Float()
  external double blurSigma;
}

final class _SkeinImageResultStruct extends ffi.Struct {
  @ffi.Int32()
  external int status;

  external ffi.Pointer<ffi.Uint8> outPtr;

  @ffi.Size()
  external int outLen;

  @ffi.Uint32()
  external int outWidth;

  @ffi.Uint32()
  external int outHeight;
}

final class _SkeinImageInfoResultStruct extends ffi.Struct {
  @ffi.Int32()
  external int status;

  @ffi.Uint32()
  external int width;

  @ffi.Uint32()
  external int height;

  @ffi.Uint32()
  external int format;

  @ffi.Size()
  external int bytesLen;
}

typedef _AbiVersionNative = ffi.Uint32 Function();
typedef _AbiVersionDart = int Function();

typedef _CrateVersionNative = ffi.Uint32 Function();
typedef _CrateVersionDart = int Function();

typedef _ResizeBytesNative = _SkeinImageResultStruct Function(
  ffi.Pointer<ffi.Uint8> inputPtr,
  ffi.Size inputLen,
  ffi.Pointer<_SkeinResizeParamsStruct> paramsPtr,
);
typedef _ResizeBytesDart = _SkeinImageResultStruct Function(
  ffi.Pointer<ffi.Uint8> inputPtr,
  int inputLen,
  ffi.Pointer<_SkeinResizeParamsStruct> paramsPtr,
);

typedef _ResizeFileNative = _SkeinImageResultStruct Function(
  ffi.Pointer<ffi.Uint8> pathPtr,
  ffi.Size pathLen,
  ffi.Size maxBytes,
  ffi.Pointer<_SkeinResizeParamsStruct> paramsPtr,
);
typedef _ResizeFileDart = _SkeinImageResultStruct Function(
  ffi.Pointer<ffi.Uint8> pathPtr,
  int pathLen,
  int maxBytes,
  ffi.Pointer<_SkeinResizeParamsStruct> paramsPtr,
);

typedef _InspectBytesNative = _SkeinImageInfoResultStruct Function(
  ffi.Pointer<ffi.Uint8> inputPtr,
  ffi.Size inputLen,
  ffi.Uint32 allowedInputFormats,
  ffi.Uint64 maxPixels,
);
typedef _InspectBytesDart = _SkeinImageInfoResultStruct Function(
  ffi.Pointer<ffi.Uint8> inputPtr,
  int inputLen,
  int allowedInputFormats,
  int maxPixels,
);

typedef _InspectFileNative = _SkeinImageInfoResultStruct Function(
  ffi.Pointer<ffi.Uint8> pathPtr,
  ffi.Size pathLen,
  ffi.Size maxBytes,
  ffi.Uint32 allowedInputFormats,
  ffi.Uint64 maxPixels,
);
typedef _InspectFileDart = _SkeinImageInfoResultStruct Function(
  ffi.Pointer<ffi.Uint8> pathPtr,
  int pathLen,
  int maxBytes,
  int allowedInputFormats,
  int maxPixels,
);

typedef _FreeBufferNative = ffi.Void Function(
  ffi.Pointer<ffi.Uint8> data,
  ffi.Size len,
);
typedef _FreeBufferDart = void Function(
  ffi.Pointer<ffi.Uint8> data,
  int len,
);

typedef _ImageCallbackNative = ffi.Void Function(
  ffi.Uint64 handle,
  ffi.Int32 rtStatus,
);

typedef _ResizeBytesAsyncNative = ffi.Int32 Function(
  ffi.Pointer<ffi.NativeFunction<SkeinRtSubmitNative>> submitFn,
  ffi.Pointer<ffi.Uint8> inputPtr,
  ffi.Size inputLen,
  ffi.Pointer<_SkeinResizeParamsStruct> paramsPtr,
  ffi.Pointer<_SkeinImageResultStruct> outResultPtr,
  ffi.Uint64 deadlineMs,
  ffi.Uint64 handle,
  ffi.Pointer<ffi.NativeFunction<_ImageCallbackNative>> callback,
);
typedef _ResizeBytesAsyncDart = int Function(
  ffi.Pointer<ffi.NativeFunction<SkeinRtSubmitNative>> submitFn,
  ffi.Pointer<ffi.Uint8> inputPtr,
  int inputLen,
  ffi.Pointer<_SkeinResizeParamsStruct> paramsPtr,
  ffi.Pointer<_SkeinImageResultStruct> outResultPtr,
  int deadlineMs,
  int handle,
  ffi.Pointer<ffi.NativeFunction<_ImageCallbackNative>> callback,
);

final class _PendingImageRequest {
  _PendingImageRequest(this.completer, this.outResultPtr, this.outputFormat);

  final Completer<ResizedImageResult> completer;
  final ffi.Pointer<_SkeinImageResultStruct> outResultPtr;
  final ImageFormat outputFormat;
}

/// Output of an image resize/transform call.
class ResizedImageResult {
  /// Creates a [ResizedImageResult].
  const ResizedImageResult({
    required this.bytes,
    required this.width,
    required this.height,
    required this.format,
  });

  /// Encoded output image bytes (with EXIF stripped by default).
  final Uint8List bytes;

  /// Output width in pixels.
  final int width;

  /// Output height in pixels.
  final int height;

  /// Output format.
  final ImageFormat format;
}

/// FFI wrapper around the compiled Rust `skein_image_native` dynamic library.
class NativeImageLibrary {
  /// Expected C ABI version. Workers refuse to start if the loaded native
  /// library reports a different value from `skein_image_abi_version()`.
  static const int expectedAbiVersion = 1;

  NativeImageLibrary._(ffi.DynamicLibrary dylib)
      : _abiVersionFn =
            dylib.lookupFunction<_AbiVersionNative, _AbiVersionDart>(
          'skein_image_abi_version',
        ),
        _crateVersionFn =
            dylib.lookupFunction<_CrateVersionNative, _CrateVersionDart>(
          'skein_image_crate_version',
        ),
        _resizeBytes =
            dylib.lookupFunction<_ResizeBytesNative, _ResizeBytesDart>(
          'skein_image_resize_bytes',
        ),
        _resizeFile = dylib.lookupFunction<_ResizeFileNative, _ResizeFileDart>(
          'skein_image_resize_file',
        ),
        _inspectBytes =
            dylib.lookupFunction<_InspectBytesNative, _InspectBytesDart>(
          'skein_image_inspect_bytes',
        ),
        _inspectFile =
            dylib.lookupFunction<_InspectFileNative, _InspectFileDart>(
          'skein_image_inspect_file',
        ),
        _freeBuffer = dylib.lookupFunction<_FreeBufferNative, _FreeBufferDart>(
          'skein_image_free',
        ) {
    try {
      _resizeBytesAsync =
          dylib.lookupFunction<_ResizeBytesAsyncNative, _ResizeBytesAsyncDart>(
        'skein_image_resize_bytes_async',
      );
    } on Object {
      _resizeBytesAsync = null;
    }
    final actualAbi = _abiVersionFn();
    if (actualAbi != expectedAbiVersion) {
      throw StateError(
        'skein_image native ABI mismatch: expected v$expectedAbiVersion, '
        'loaded library reports v$actualAbi.',
      );
    }
    abiVersion = actualAbi;
    final packed = _crateVersionFn();
    final major = (packed >> 16) & 0xFFFF;
    final minor = (packed >> 8) & 0xFF;
    final patch = packed & 0xFF;
    crateVersion = '$major.$minor.$patch';
  }

  /// Opens the native library from [libraryPath], `SKEIN_IMAGE_LIB_PATH`, or
  /// standard workspace build locations, verifying ABI compatibility.
  factory NativeImageLibrary.open({String? libraryPath}) {
    final resolvedPath = resolveLibraryPath(explicitPath: libraryPath);
    final dylib = ffi.DynamicLibrary.open(resolvedPath);
    return NativeImageLibrary._(dylib);
  }

  /// Attempts to open the native library, returning `null` if the binary is
  /// not present on this platform. ABI mismatches still throw [StateError].
  static NativeImageLibrary? tryOpen({String? libraryPath}) {
    final resolved = tryResolveLibraryPath(explicitPath: libraryPath);
    if (resolved == null) {
      return null;
    }
    final dylib = ffi.DynamicLibrary.open(resolved);
    return NativeImageLibrary._(dylib);
  }

  final _AbiVersionDart _abiVersionFn;
  final _CrateVersionDart _crateVersionFn;
  final _ResizeBytesDart _resizeBytes;
  final _ResizeFileDart _resizeFile;
  final _InspectBytesDart _inspectBytes;
  final _InspectFileDart _inspectFile;
  final _FreeBufferDart _freeBuffer;
  _ResizeBytesAsyncDart? _resizeBytesAsync;

  int _nextHandle = 1;
  final Map<int, _PendingImageRequest> _pending = {};
  ffi.NativeCallable<_ImageCallbackNative>? _asyncCallback;

  /// Whether the loaded native library supports async execution via
  /// `libskein_runtime`.
  bool get supportsAsync => _resizeBytesAsync != null;

  /// Verified C ABI version reported by the loaded native library.
  late final int abiVersion;

  /// Semantic version of the loaded Rust crate (e.g. `'0.1.0'`).
  late final String crateVersion;

  /// Returns the platform-specific dynamic library filename.
  static String get libraryFileName {
    if (Platform.isMacOS) {
      return 'libskein_image_native.dylib';
    }
    if (Platform.isWindows) {
      return 'skein_image_native.dll';
    }
    return 'libskein_image_native.so';
  }

  /// Attempts to resolve the path to the compiled Rust dynamic library,
  /// returning `null` if it cannot be found.
  /// Attempts to locate the compiled Rust dynamic library using Core's
  /// [NativeLibraryResolver] (checks `explicitPath`, `SKEIN_IMAGE_LIB_PATH`,
  /// `SKEIN_NATIVE_DIR`/`nativeDir`, `./native/<platform>/`, and local build
  /// fallbacks).
  static String? tryResolveLibraryPath({
    String? explicitPath,
    String? nativeDir,
  }) {
    return NativeLibraryResolver.tryResolve(
      'skein_image',
      explicitPath: explicitPath,
      nativeDir: nativeDir,
      envOverrideKey: 'SKEIN_IMAGE_LIB_PATH',
      packageName: 'skein_image',
      devFallbacks: <String>[
        'native/target/release/$libraryFileName',
        'native/target/debug/$libraryFileName',
        'packages/hybrid/skein_image/native/target/release/$libraryFileName',
        'packages/hybrid/skein_image/native/target/debug/$libraryFileName',
        '../skein_image/native/target/release/$libraryFileName',
        '../../packages/hybrid/skein_image/native/target/release/$libraryFileName',
      ],
    );
  }

  /// Resolves the path to the compiled Rust dynamic library.
  static String resolveLibraryPath({
    String? explicitPath,
    String? nativeDir,
  }) {
    return NativeLibraryResolver.resolve(
      'skein_image',
      explicitPath: explicitPath,
      nativeDir: nativeDir,
      envOverrideKey: 'SKEIN_IMAGE_LIB_PATH',
      packageName: 'skein_image',
      devFallbacks: <String>[
        'native/target/release/$libraryFileName',
        'native/target/debug/$libraryFileName',
        'packages/hybrid/skein_image/native/target/release/$libraryFileName',
        'packages/hybrid/skein_image/native/target/debug/$libraryFileName',
        '../skein_image/native/target/release/$libraryFileName',
        '../../packages/hybrid/skein_image/native/target/release/$libraryFileName',
      ],
    );
  }

  /// Resizes/transforms an image from an in-memory [Uint8List].
  ResizedImageResult resizeBytes(
    Uint8List input, {
    required int targetWidth,
    required int targetHeight,
    required int maxTargetWidth,
    required int maxTargetHeight,
    required int maxPixels,
    required int allowedInputFormats,
    required ImageFormat outputFormat,
    required int quality,
    ImageFit fit = ImageFit.cover,
    ResizeFilter filter = ResizeFilter.catmullRom,
    bool withoutEnlargement = false,
    ImageRotation rotate = ImageRotation.none,
    bool flipHorizontal = false,
    bool flipVertical = false,
    bool grayscale = false,
    bool allowKeepDimensions = false,
    bool stripMetadata = true,
    double blurSigma = 0.0,
  }) {
    final inputPtr = pkg_ffi.malloc<ffi.Uint8>(input.length);
    final paramsPtr = pkg_ffi.calloc<_SkeinResizeParamsStruct>();
    try {
      inputPtr.asTypedList(input.length).setAll(0, input);
      _fillParams(
        paramsPtr.ref,
        targetWidth: targetWidth,
        targetHeight: targetHeight,
        maxTargetWidth: maxTargetWidth,
        maxTargetHeight: maxTargetHeight,
        maxPixels: maxPixels,
        allowedInputFormats: allowedInputFormats,
        outputFormat: outputFormat,
        quality: quality,
        fit: fit,
        filter: filter,
        withoutEnlargement: withoutEnlargement,
        rotate: rotate,
        flipHorizontal: flipHorizontal,
        flipVertical: flipVertical,
        grayscale: grayscale,
        allowKeepDimensions: allowKeepDimensions,
        stripMetadata: stripMetadata,
        blurSigma: blurSigma,
      );

      final result = _resizeBytes(inputPtr, input.length, paramsPtr);
      return _consumeResult(result, outputFormat);
    } finally {
      pkg_ffi.malloc.free(inputPtr);
      pkg_ffi.calloc.free(paramsPtr);
    }
  }

  ffi.Pointer<ffi.NativeFunction<_ImageCallbackNative>> _ensureAsyncCallback() {
    var cb = _asyncCallback;
    if (cb == null) {
      cb = ffi.NativeCallable<_ImageCallbackNative>.listener(_onAsyncComplete);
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
            operation: 'skein_image_resize_bytes_async',
          ),
        );
        return;
      }
      final result = _consumeResult(req.outResultPtr.ref, req.outputFormat);
      req.completer.complete(result);
    } catch (error, stackTrace) {
      req.completer.completeError(error, stackTrace);
    } finally {
      pkg_ffi.calloc.free(req.outResultPtr);
    }
  }

  /// Resizes/transforms an image asynchronously on Core's shared
  /// [NativeRuntime] thread pool without blocking the calling Dart isolate.
  ///
  /// Throws [NativeRuntimeOverloaded] (HTTP 503) when the bounded queue is full
  /// or [NativeRuntimeTimeout] (HTTP 504) if [timeout] expires before starting.
  Future<ResizedImageResult> resizeBytesAsync(
    Uint8List input, {
    required NativeRuntime runtime,
    required int targetWidth,
    required int targetHeight,
    required int maxTargetWidth,
    required int maxTargetHeight,
    required int maxPixels,
    required int allowedInputFormats,
    required ImageFormat outputFormat,
    required int quality,
    ImageFit fit = ImageFit.cover,
    ResizeFilter filter = ResizeFilter.catmullRom,
    bool withoutEnlargement = false,
    ImageRotation rotate = ImageRotation.none,
    bool flipHorizontal = false,
    bool flipVertical = false,
    bool grayscale = false,
    bool allowKeepDimensions = false,
    bool stripMetadata = true,
    double blurSigma = 0.0,
    Duration? timeout,
  }) {
    final asyncFn = _resizeBytesAsync;
    if (asyncFn == null) {
      throw StateError(
        'Loaded skein_image_native library does not export '
        'skein_image_resize_bytes_async. Rebuild the native library.',
      );
    }
    if (input.isEmpty) {
      throw const UnprocessableEntityException('Image payload is empty.');
    }
    final deadlineMs = timeout != null
        ? DateTime.now().millisecondsSinceEpoch + timeout.inMilliseconds
        : 0;
    final inputPtr = pkg_ffi.malloc<ffi.Uint8>(input.length);
    final paramsPtr = pkg_ffi.calloc<_SkeinResizeParamsStruct>();
    final outResultPtr = pkg_ffi.calloc<_SkeinImageResultStruct>();
    final handle = _nextHandle++;
    final completer = Completer<ResizedImageResult>();
    _pending[handle] =
        _PendingImageRequest(completer, outResultPtr, outputFormat);

    try {
      inputPtr.asTypedList(input.length).setAll(0, input);
      _fillParams(
        paramsPtr.ref,
        targetWidth: targetWidth,
        targetHeight: targetHeight,
        maxTargetWidth: maxTargetWidth,
        maxTargetHeight: maxTargetHeight,
        maxPixels: maxPixels,
        allowedInputFormats: allowedInputFormats,
        outputFormat: outputFormat,
        quality: quality,
        fit: fit,
        filter: filter,
        withoutEnlargement: withoutEnlargement,
        rotate: rotate,
        flipHorizontal: flipHorizontal,
        flipVertical: flipVertical,
        grayscale: grayscale,
        allowKeepDimensions: allowKeepDimensions,
        stripMetadata: stripMetadata,
        blurSigma: blurSigma,
      );

      final rtStatus = asyncFn(
        runtime.submitPointer,
        inputPtr,
        input.length,
        paramsPtr,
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
          operation: 'skein_image_resize_bytes_async',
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
      // Rust copied input bytes and params synchronously before returning.
      pkg_ffi.malloc.free(inputPtr);
      pkg_ffi.calloc.free(paramsPtr);
    }

    return completer.future;
  }

  /// Resizes/transforms an image directly from a temporary file at [filePath].
  ResizedImageResult resizeFile(
    String filePath, {
    required int maxBytes,
    required int targetWidth,
    required int targetHeight,
    required int maxTargetWidth,
    required int maxTargetHeight,
    required int maxPixels,
    required int allowedInputFormats,
    required ImageFormat outputFormat,
    required int quality,
    ImageFit fit = ImageFit.cover,
    ResizeFilter filter = ResizeFilter.catmullRom,
    bool withoutEnlargement = false,
    ImageRotation rotate = ImageRotation.none,
    bool flipHorizontal = false,
    bool flipVertical = false,
    bool grayscale = false,
    bool allowKeepDimensions = false,
    bool stripMetadata = true,
    double blurSigma = 0.0,
  }) {
    final pathBytes = utf8.encode(filePath);
    final pathPtr = pkg_ffi.malloc<ffi.Uint8>(pathBytes.length);
    final paramsPtr = pkg_ffi.calloc<_SkeinResizeParamsStruct>();
    try {
      pathPtr.asTypedList(pathBytes.length).setAll(0, pathBytes);
      _fillParams(
        paramsPtr.ref,
        targetWidth: targetWidth,
        targetHeight: targetHeight,
        maxTargetWidth: maxTargetWidth,
        maxTargetHeight: maxTargetHeight,
        maxPixels: maxPixels,
        allowedInputFormats: allowedInputFormats,
        outputFormat: outputFormat,
        quality: quality,
        fit: fit,
        filter: filter,
        withoutEnlargement: withoutEnlargement,
        rotate: rotate,
        flipHorizontal: flipHorizontal,
        flipVertical: flipVertical,
        grayscale: grayscale,
        allowKeepDimensions: allowKeepDimensions,
        stripMetadata: stripMetadata,
        blurSigma: blurSigma,
      );

      final result =
          _resizeFile(pathPtr, pathBytes.length, maxBytes, paramsPtr);
      return _consumeResult(result, outputFormat);
    } finally {
      pkg_ffi.malloc.free(pathPtr);
      pkg_ffi.calloc.free(paramsPtr);
    }
  }

  /// Inspects image format and dimensions from header bytes without full decode.
  ImageInfo inspectBytes(
    Uint8List input, {
    required int allowedInputFormats,
    required int maxPixels,
  }) {
    final inputPtr = pkg_ffi.malloc<ffi.Uint8>(input.length);
    try {
      inputPtr.asTypedList(input.length).setAll(0, input);
      final result = _inspectBytes(
        inputPtr,
        input.length,
        allowedInputFormats,
        maxPixels,
      );
      return _consumeInfoResult(result);
    } finally {
      pkg_ffi.malloc.free(inputPtr);
    }
  }

  /// Inspects image format and dimensions from a temporary file on disk.
  ImageInfo inspectFile(
    String filePath, {
    required int maxBytes,
    required int allowedInputFormats,
    required int maxPixels,
  }) {
    final pathBytes = utf8.encode(filePath);
    final pathPtr = pkg_ffi.malloc<ffi.Uint8>(pathBytes.length);
    try {
      pathPtr.asTypedList(pathBytes.length).setAll(0, pathBytes);
      final result = _inspectFile(
        pathPtr,
        pathBytes.length,
        maxBytes,
        allowedInputFormats,
        maxPixels,
      );
      return _consumeInfoResult(result);
    } finally {
      pkg_ffi.malloc.free(pathPtr);
    }
  }

  void _fillParams(
    _SkeinResizeParamsStruct ref, {
    required int targetWidth,
    required int targetHeight,
    required int maxTargetWidth,
    required int maxTargetHeight,
    required int maxPixels,
    required int allowedInputFormats,
    required ImageFormat outputFormat,
    required int quality,
    required ImageFit fit,
    required ResizeFilter filter,
    required bool withoutEnlargement,
    required ImageRotation rotate,
    required bool flipHorizontal,
    required bool flipVertical,
    required bool grayscale,
    required bool allowKeepDimensions,
    required bool stripMetadata,
    required double blurSigma,
  }) {
    var flags = 0;
    if (flipHorizontal) flags |= _flagFlipHorizontal;
    if (flipVertical) flags |= _flagFlipVertical;
    if (grayscale) flags |= _flagGrayscale;
    if (allowKeepDimensions) flags |= _flagAllowKeepDimensions;

    ref.abiVersion = expectedAbiVersion;
    ref.targetWidth = targetWidth;
    ref.targetHeight = targetHeight;
    ref.maxTargetWidth = maxTargetWidth;
    ref.maxTargetHeight = maxTargetHeight;
    ref.maxPixels = maxPixels;
    ref.allowedInputFormats = allowedInputFormats;
    ref.outputFormat = outputFormat.bit;
    ref.quality = quality.clamp(1, 100);
    ref.fitMode = fit.code;
    ref.filter = filter.code;
    ref.withoutEnlargement = withoutEnlargement ? 1 : 0;
    ref.rotateDegrees = rotate.degrees;
    ref.flags = flags;
    ref.stripMetadata = stripMetadata ? 1 : 0;
    ref.blurSigma = blurSigma;
  }

  ResizedImageResult _consumeResult(
    _SkeinImageResultStruct result,
    ImageFormat outputFormat,
  ) {
    try {
      if (result.status == _statusOk) {
        final copy = Uint8List.fromList(
          result.outPtr.asTypedList(result.outLen),
        );
        return ResizedImageResult(
          bytes: copy,
          width: result.outWidth,
          height: result.outHeight,
          format: outputFormat,
        );
      }

      _throwNativeError(result.status);
    } finally {
      if (result.outPtr != ffi.nullptr && result.outLen > 0) {
        _freeBuffer(result.outPtr, result.outLen);
      }
    }
  }

  ImageInfo _consumeInfoResult(_SkeinImageInfoResultStruct result) {
    if (result.status == _statusOk) {
      return ImageInfo(
        width: result.width,
        height: result.height,
        format: ImageFormat.fromBit(result.format),
        bytes: result.bytesLen,
      );
    }

    _throwNativeError(result.status);
  }

  Never _throwNativeError(int status) {
    switch (status) {
      case _statusErrUnsupportedFormat:
        throw const UnsupportedMediaTypeException(
          'Unsupported or unrecognized image format.',
        );
      case _statusErrDisallowedFormat:
        throw const UnsupportedMediaTypeException(
          'Image format is not allowed by server configuration.',
        );
      case _statusErrPayloadTooLarge:
        throw const PayloadTooLargeException(0);
      case _statusErrEmptyInput:
        throw const UnprocessableEntityException('Image payload is empty.');
      case _statusErrCorruptHeader:
        throw const UnprocessableEntityException(
          'Corrupt or unreadable image header.',
        );
      case _statusErrZeroDimensions:
        throw const UnprocessableEntityException(
          'Image has zero width or height.',
        );
      case _statusErrMaxPixelsExceeded:
        throw const UnprocessableEntityException(
          'Image pixel count exceeds maxPixels limit.',
        );
      case _statusErrDecodeFailed:
        throw const UnprocessableEntityException(
          'Failed to decode image payload.',
        );
      case _statusErrInvalidParams:
        throw const UnprocessableEntityException(
          'Invalid image transform parameters.',
        );
      case _statusErrTargetTooLarge:
        throw const UnprocessableEntityException(
          'Requested target dimensions exceed configured maximum.',
        );
      case _statusErrAbiMismatch:
        throw const HttpException(
          statusCode: HttpStatus.internalServerError,
          title: 'Internal Server Error',
          detail: 'Native image ABI version mismatch.',
        );
      case _statusErrFileIo:
        throw const HttpException(
          statusCode: HttpStatus.internalServerError,
          title: 'Internal Server Error',
          detail: 'Failed to read temporary image file.',
        );
      case _statusErrEncodeFailed:
        throw const HttpException(
          statusCode: HttpStatus.internalServerError,
          title: 'Internal Server Error',
          detail: 'Failed to encode output image.',
        );
      case _statusErrResizeFailed:
        throw const HttpException(
          statusCode: HttpStatus.internalServerError,
          title: 'Internal Server Error',
          detail: 'Native image resize operation failed.',
        );
      case _statusErrPanic:
        throw const HttpException(
          statusCode: HttpStatus.internalServerError,
          title: 'Internal Server Error',
          detail: 'Native image processor panicked.',
        );
      default:
        throw const HttpException(
          statusCode: HttpStatus.internalServerError,
          title: 'Internal Server Error',
          detail: 'Native image processing failed.',
        );
    }
  }
}
