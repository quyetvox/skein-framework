import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:typed_data';

import 'package:ffi/ffi.dart' as pkg_ffi;
import 'package:skein/skein.dart';

const int _expectedAbiVersion = 1;

const int _statusOk = 0;
const int _statusErrInvalidParams = 1;
const int _statusErrParseFailed = 2;
const int _statusErrPayloadTooLarge = 3;
const int _statusErrSheetNotFound = 4;
const int _statusErrPanic = 5;

const int _kindCsv = 1;
const int _kindExcel = 2;
const int _kindPdf = 3;

final class _SkeinDocResultStruct extends ffi.Struct {
  @ffi.Int32()
  external int status;

  external ffi.Pointer<ffi.Uint8> outPtr;

  @ffi.Size()
  external int outLen;
}

typedef _AbiVersionNative = ffi.Uint32 Function();
typedef _AbiVersionDart = int Function();

typedef _CsvToJsonNative = _SkeinDocResultStruct Function(
  ffi.Pointer<ffi.Uint8> inputPtr,
  ffi.Size inputLen,
  ffi.Uint8 delimiter,
  ffi.Uint8 hasHeader,
  ffi.Size maxBytes,
);
typedef _CsvToJsonDart = _SkeinDocResultStruct Function(
  ffi.Pointer<ffi.Uint8> inputPtr,
  int inputLen,
  int delimiter,
  int hasHeader,
  int maxBytes,
);

typedef _ExcelToJsonNative = _SkeinDocResultStruct Function(
  ffi.Pointer<ffi.Uint8> inputPtr,
  ffi.Size inputLen,
  ffi.Uint32 sheetIndex,
  ffi.Size maxBytes,
);
typedef _ExcelToJsonDart = _SkeinDocResultStruct Function(
  ffi.Pointer<ffi.Uint8> inputPtr,
  int inputLen,
  int sheetIndex,
  int maxBytes,
);

typedef _PdfToTextNative = _SkeinDocResultStruct Function(
  ffi.Pointer<ffi.Uint8> inputPtr,
  ffi.Size inputLen,
  ffi.Size maxBytes,
);
typedef _PdfToTextDart = _SkeinDocResultStruct Function(
  ffi.Pointer<ffi.Uint8> inputPtr,
  int inputLen,
  int maxBytes,
);

typedef _DocCallbackNative = ffi.Void Function(
  ffi.Uint64 handle,
  ffi.Int32 rtStatus,
);

typedef _ParseAsyncNative = ffi.Int32 Function(
  ffi.Pointer<ffi.NativeFunction<SkeinRtSubmitNative>> submitFn,
  ffi.Uint32 kind,
  ffi.Pointer<ffi.Uint8> inputPtr,
  ffi.Size inputLen,
  ffi.Uint32 arg1,
  ffi.Uint32 arg2,
  ffi.Size maxBytes,
  ffi.Pointer<_SkeinDocResultStruct> outResultPtr,
  ffi.Uint64 deadlineMs,
  ffi.Uint64 handle,
  ffi.Pointer<ffi.NativeFunction<_DocCallbackNative>> callback,
);
typedef _ParseAsyncDart = int Function(
  ffi.Pointer<ffi.NativeFunction<SkeinRtSubmitNative>> submitFn,
  int kind,
  ffi.Pointer<ffi.Uint8> inputPtr,
  int inputLen,
  int arg1,
  int arg2,
  int maxBytes,
  ffi.Pointer<_SkeinDocResultStruct> outResultPtr,
  int deadlineMs,
  int handle,
  ffi.Pointer<ffi.NativeFunction<_DocCallbackNative>> callback,
);

typedef _FreeBufferNative = ffi.Void Function(
  ffi.Pointer<ffi.Uint8> data,
  ffi.Size len,
);
typedef _FreeBufferDart = void Function(
  ffi.Pointer<ffi.Uint8> data,
  int len,
);

final class _PendingDocRequest {
  _PendingDocRequest(this.completer, this.outResultPtr);

  final Completer<Uint8List> completer;
  final ffi.Pointer<_SkeinDocResultStruct> outResultPtr;
}

/// Optional Rust FFI bindings for `skein_doc`.
class NativeDocBindings {
  NativeDocBindings._(
    this._csvToJson,
    this._excelToJson,
    this._pdfToText,
    this._parseAsync,
    this._free,
  );

  final _CsvToJsonDart _csvToJson;
  final _ExcelToJsonDart _excelToJson;
  final _PdfToTextDart _pdfToText;
  final _ParseAsyncDart? _parseAsync;
  final _FreeBufferDart _free;

  int _nextHandle = 1;
  final Map<int, _PendingDocRequest> _pending = {};
  ffi.NativeCallable<_DocCallbackNative>? _asyncCallback;

  /// Whether the loaded native library supports async execution on
  /// `libskein_runtime`.
  bool get supportsAsync => _parseAsync != null;

  static final Map<String, NativeDocBindings> _cache = {};

  /// Platform-specific shared library filename.
  static String get libraryFileName =>
      NativeLibraryResolver.fileNameFor('skein_doc');

  /// Attempts to resolve and load `skein_doc`, returning `null` if missing or
  /// ABI-incompatible.
  static NativeDocBindings? tryLoad({
    String? libraryPath,
    String? nativeDir,
  }) {
    final fileName = libraryFileName;
    final resolved = NativeLibraryResolver.tryResolve(
      'skein_doc',
      packageName: 'skein_doc',
      explicitPath: libraryPath,
      nativeDir: nativeDir,
      envOverrideKey: 'SKEIN_DOC_NATIVE_LIB',
      devFallbacks: <String>[
        'native/target/release/$fileName',
        'packages/hybrid/skein_doc/native/target/release/$fileName',
        '../../packages/hybrid/skein_doc/native/target/release/$fileName',
        '../../../packages/hybrid/skein_doc/native/target/release/$fileName',
      ],
    );
    if (resolved == null) return null;

    final cached = _cache[resolved];
    if (cached != null) return cached;

    try {
      final lib = ffi.DynamicLibrary.open(resolved);
      final abiFn = lib
          .lookup<ffi.NativeFunction<_AbiVersionNative>>(
              'skein_doc_abi_version')
          .asFunction<_AbiVersionDart>();
      if (abiFn() != _expectedAbiVersion) {
        return null;
      }
      final csvFn = lib
          .lookup<ffi.NativeFunction<_CsvToJsonNative>>('skein_doc_csv_to_json')
          .asFunction<_CsvToJsonDart>();
      final excelFn = lib
          .lookup<ffi.NativeFunction<_ExcelToJsonNative>>(
              'skein_doc_excel_to_json')
          .asFunction<_ExcelToJsonDart>();
      final pdfFn = lib
          .lookup<ffi.NativeFunction<_PdfToTextNative>>('skein_doc_pdf_to_text')
          .asFunction<_PdfToTextDart>();
      final freeFn = lib
          .lookup<ffi.NativeFunction<_FreeBufferNative>>('skein_doc_free')
          .asFunction<_FreeBufferDart>();
      _ParseAsyncDart? parseAsyncFn;
      try {
        parseAsyncFn = lib
            .lookup<ffi.NativeFunction<_ParseAsyncNative>>(
                'skein_doc_parse_async')
            .asFunction<_ParseAsyncDart>();
      } on Object {
        parseAsyncFn = null;
      }
      final bindings =
          NativeDocBindings._(csvFn, excelFn, pdfFn, parseAsyncFn, freeFn);
      _cache[resolved] = bindings;
      return bindings;
    } on Object {
      return null;
    }
  }

  /// Parses CSV bytes synchronously into UTF-8 JSON bytes.
  Uint8List csvToJsonBytes(
    Uint8List input, {
    int delimiter = 0x2C,
    bool hasHeader = true,
    int maxBytes = 0,
  }) {
    final inputPtr =
        input.isEmpty ? ffi.nullptr : pkg_ffi.malloc<ffi.Uint8>(input.length);
    try {
      if (input.isNotEmpty) {
        inputPtr.asTypedList(input.length).setAll(0, input);
      }
      return _consumeResult(
        _csvToJson(
            inputPtr, input.length, delimiter, hasHeader ? 1 : 0, maxBytes),
      );
    } finally {
      if (input.isNotEmpty) {
        pkg_ffi.malloc.free(inputPtr);
      }
    }
  }

  /// Parses Excel workbook bytes synchronously into UTF-8 JSON bytes.
  Uint8List excelToJsonBytes(
    Uint8List input, {
    int sheetIndex = 0,
    int maxBytes = 0,
  }) {
    final inputPtr = pkg_ffi.malloc<ffi.Uint8>(input.length);
    try {
      inputPtr.asTypedList(input.length).setAll(0, input);
      return _consumeResult(
        _excelToJson(inputPtr, input.length, sheetIndex, maxBytes),
      );
    } finally {
      pkg_ffi.malloc.free(inputPtr);
    }
  }

  /// Extracts UTF-8 plain text from PDF bytes synchronously.
  Uint8List pdfToTextBytes(
    Uint8List input, {
    int maxBytes = 0,
  }) {
    final inputPtr = pkg_ffi.malloc<ffi.Uint8>(input.length);
    try {
      inputPtr.asTypedList(input.length).setAll(0, input);
      return _consumeResult(
        _pdfToText(inputPtr, input.length, maxBytes),
      );
    } finally {
      pkg_ffi.malloc.free(inputPtr);
    }
  }

  Future<Uint8List> _parseAsyncBytes({
    required NativeRuntime runtime,
    required int kind,
    required Uint8List input,
    int arg1 = 0,
    int arg2 = 0,
    int maxBytes = 0,
    Duration? timeout,
  }) {
    final asyncFn = _parseAsync;
    if (asyncFn == null) {
      throw StateError(
        'Loaded skein_doc library does not export skein_doc_parse_async.',
      );
    }
    if (maxBytes > 0 && input.length > maxBytes) {
      return Future<Uint8List>.error(PayloadTooLargeException(maxBytes));
    }
    final deadlineMs = timeout != null
        ? DateTime.now().millisecondsSinceEpoch + timeout.inMilliseconds
        : 0;
    final inputPtr =
        input.isEmpty ? ffi.nullptr : pkg_ffi.malloc<ffi.Uint8>(input.length);
    final outResultPtr = pkg_ffi.calloc<_SkeinDocResultStruct>();
    final handle = _nextHandle++;
    final completer = Completer<Uint8List>();
    _pending[handle] = _PendingDocRequest(completer, outResultPtr);

    try {
      if (input.isNotEmpty) {
        inputPtr.asTypedList(input.length).setAll(0, input);
      }
      final rtStatus = asyncFn(
        runtime.submitPointer,
        kind,
        inputPtr,
        input.length,
        arg1,
        arg2,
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
          operation: 'skein_doc_parse_async',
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
      if (input.isNotEmpty) {
        pkg_ffi.malloc.free(inputPtr);
      }
    }

    return completer.future;
  }

  /// Parses CSV bytes asynchronously on [runtime].
  Future<Uint8List> csvToJsonBytesAsync(
    Uint8List input, {
    required NativeRuntime runtime,
    int delimiter = 0x2C,
    bool hasHeader = true,
    int maxBytes = 0,
    Duration? timeout,
  }) =>
      _parseAsyncBytes(
        runtime: runtime,
        kind: _kindCsv,
        input: input,
        arg1: delimiter,
        arg2: hasHeader ? 1 : 0,
        maxBytes: maxBytes,
        timeout: timeout,
      );

  /// Parses Excel bytes asynchronously on [runtime].
  Future<Uint8List> excelToJsonBytesAsync(
    Uint8List input, {
    required NativeRuntime runtime,
    int sheetIndex = 0,
    int maxBytes = 0,
    Duration? timeout,
  }) =>
      _parseAsyncBytes(
        runtime: runtime,
        kind: _kindExcel,
        input: input,
        arg1: sheetIndex,
        maxBytes: maxBytes,
        timeout: timeout,
      );

  /// Extracts PDF text asynchronously on [runtime].
  Future<Uint8List> pdfToTextBytesAsync(
    Uint8List input, {
    required NativeRuntime runtime,
    int maxBytes = 0,
    Duration? timeout,
  }) =>
      _parseAsyncBytes(
        runtime: runtime,
        kind: _kindPdf,
        input: input,
        maxBytes: maxBytes,
        timeout: timeout,
      );

  ffi.Pointer<ffi.NativeFunction<_DocCallbackNative>> _ensureAsyncCallback() {
    var cb = _asyncCallback;
    if (cb == null) {
      cb = ffi.NativeCallable<_DocCallbackNative>.listener(_onAsyncComplete);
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
            operation: 'skein_doc_parse_async',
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

  Uint8List _consumeResult(_SkeinDocResultStruct result) {
    try {
      if (result.status == _statusOk) {
        if (result.outPtr == ffi.nullptr || result.outLen == 0) {
          return Uint8List(0);
        }
        return Uint8List.fromList(result.outPtr.asTypedList(result.outLen));
      }
      _throwDocError(result.status);
    } finally {
      if (result.outPtr != ffi.nullptr && result.outLen > 0) {
        _free(result.outPtr, result.outLen);
      }
    }
  }

  Never _throwDocError(int status) {
    switch (status) {
      case _statusErrPayloadTooLarge:
        throw const PayloadTooLargeException(0);
      case _statusErrSheetNotFound:
        throw RangeError('Requested Excel sheet index does not exist.');
      case _statusErrParseFailed:
        throw const FormatException('Failed to parse document payload.');
      case _statusErrInvalidParams:
        throw ArgumentError('Invalid skein_doc input parameters.');
      case _statusErrPanic:
        throw StateError('skein_doc native processor panicked.');
      default:
        throw StateError('skein_doc failed with status $status.');
    }
  }
}

/// Decodes a UTF-8 JSON buffer produced by [NativeDocBindings].
Object? decodeDocJson(Uint8List bytes) => jsonDecode(utf8.decode(bytes));
