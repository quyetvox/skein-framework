import 'dart:convert';
import 'dart:typed_data';

import 'package:skein/skein.dart';

import 'ffi_bindings.dart';

/// Parsed spreadsheet sheet returned by [SkeinDoc.parseExcel].
final class ExcelSheetData {
  const ExcelSheetData({
    required this.sheet,
    required this.sheets,
    required this.rows,
  });

  final String sheet;
  final List<String> sheets;
  final List<List<Object?>> rows;
}

/// High-level API for parsing CSV, Excel (`.xlsx`/`.xls`/`.ods`), and PDF files
/// via Rust FFI on Core's shared [NativeRuntime] thread pool.
class SkeinDoc {
  SkeinDoc({
    this.runtime,
    String? libraryPath,
    String? nativeDir,
    this.maxBytes = 20 * 1024 * 1024,
  }) : _native = NativeDocBindings.tryLoad(
          libraryPath: libraryPath,
          nativeDir: nativeDir,
        );

  final NativeRuntime? runtime;
  final NativeDocBindings? _native;
  final int maxBytes;

  bool get isNativeAvailable => _native != null;

  NativeDocBindings _requireNative() {
    final native = _native;
    if (native == null) {
      throw StateError(
        'Native library ${NativeDocBindings.libraryFileName} not found.',
      );
    }
    return native;
  }

  /// Parses CSV bytes into a list of maps (when [hasHeader] is true) or rows.
  Future<List<Object?>> parseCsv(
    Uint8List input, {
    String delimiter = ',',
    bool hasHeader = true,
    Duration? timeout,
  }) async {
    final native = _requireNative();
    final delimByte = delimiter.isEmpty ? 0x2C : delimiter.codeUnitAt(0);
    final rt = runtime;
    final bytes = (rt != null && native.supportsAsync)
        ? await native.csvToJsonBytesAsync(
            input,
            runtime: rt,
            delimiter: delimByte,
            hasHeader: hasHeader,
            maxBytes: maxBytes,
            timeout: timeout,
          )
        : native.csvToJsonBytes(
            input,
            delimiter: delimByte,
            hasHeader: hasHeader,
            maxBytes: maxBytes,
          );
    return (decodeDocJson(bytes) as List<Object?>);
  }

  /// Parses an Excel/ODS workbook sheet into [ExcelSheetData].
  Future<ExcelSheetData> parseExcel(
    Uint8List input, {
    int sheetIndex = 0,
    Duration? timeout,
  }) async {
    final native = _requireNative();
    final rt = runtime;
    final bytes = (rt != null && native.supportsAsync)
        ? await native.excelToJsonBytesAsync(
            input,
            runtime: rt,
            sheetIndex: sheetIndex,
            maxBytes: maxBytes,
            timeout: timeout,
          )
        : native.excelToJsonBytes(
            input,
            sheetIndex: sheetIndex,
            maxBytes: maxBytes,
          );
    final decoded = decodeDocJson(bytes) as Map<String, Object?>;
    final rows = (decoded['rows'] as List<Object?>)
        .map((r) => (r as List<Object?>).toList())
        .toList();
    return ExcelSheetData(
      sheet: decoded['sheet']! as String,
      sheets: (decoded['sheets']! as List<Object?>).cast<String>(),
      rows: rows,
    );
  }

  /// Extracts plain text from a PDF document.
  Future<String> extractPdfText(
    Uint8List input, {
    Duration? timeout,
  }) async {
    final native = _requireNative();
    final rt = runtime;
    final bytes = (rt != null && native.supportsAsync)
        ? await native.pdfToTextBytesAsync(
            input,
            runtime: rt,
            maxBytes: maxBytes,
            timeout: timeout,
          )
        : native.pdfToTextBytes(
            input,
            maxBytes: maxBytes,
          );
    return utf8.decode(bytes);
  }
}
