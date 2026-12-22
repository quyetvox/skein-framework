import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:skein/skein.dart';

import 'ffi_bindings.dart';
import 'format.dart';

/// Pure-Dart fallback implementation for [ImagePlugin] and isolate image tasks.
///
/// Used both for Phase 0 benchmarking (comparing pure Dart vs Rust FFI) and as
/// a fallback when the compiled Rust native binary is unavailable on a target
/// platform. Supports header inspection and full PNG decode/resize/encode with
/// zero external dependencies (`dart:io` `zlib` only).
class PureDartImageBackend {
  /// Creates a [PureDartImageBackend].
  const PureDartImageBackend();

  /// Inspects image headers without full pixel decoding.
  ImageInfo inspectBytes(
    Uint8List input, {
    required int allowedInputFormats,
    required int maxPixels,
  }) {
    if (input.isEmpty) {
      throw const UnprocessableEntityException('Image payload is empty.');
    }
    if (maxPixels <= 0) {
      throw const UnprocessableEntityException(
        'Invalid image transform parameters.',
      );
    }

    final format = _detectFormat(input);
    if (format == null) {
      throw const UnsupportedMediaTypeException(
        'Unsupported or unrecognized image format.',
      );
    }
    if ((format.bit & allowedInputFormats) == 0) {
      throw const UnsupportedMediaTypeException(
        'Image format is not allowed by server configuration.',
      );
    }

    final (w, h) = _readHeaderDimensions(input, format);
    if (w <= 0 || h <= 0) {
      throw const UnprocessableEntityException(
        'Image has zero width or height.',
      );
    }
    if (w * h > maxPixels) {
      throw const UnprocessableEntityException(
        'Image pixel count exceeds maxPixels limit.',
      );
    }

    return ImageInfo(
      width: w,
      height: h,
      format: format,
      bytes: input.length,
    );
  }

  /// Inspects image headers from a temporary file while enforcing [maxBytes].
  ImageInfo inspectFile(
    String filePath, {
    required int maxBytes,
    required int allowedInputFormats,
    required int maxPixels,
  }) {
    final bytes = _readFileBounded(filePath, maxBytes);
    return inspectBytes(
      bytes,
      allowedInputFormats: allowedInputFormats,
      maxPixels: maxPixels,
    );
  }

  /// Resizes/transforms an image in pure Dart (PNG decode/encode).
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
    if (targetWidth == 0 && targetHeight == 0 && !allowKeepDimensions) {
      throw const UnprocessableEntityException(
        'Invalid image transform parameters.',
      );
    }
    if (maxTargetWidth <= 0 || maxTargetHeight <= 0) {
      throw const UnprocessableEntityException(
        'Invalid image transform parameters.',
      );
    }
    if (targetWidth > maxTargetWidth || targetHeight > maxTargetHeight) {
      throw const UnprocessableEntityException(
        'Requested target dimensions exceed configured maximum.',
      );
    }

    final info = inspectBytes(
      input,
      allowedInputFormats: allowedInputFormats,
      maxPixels: maxPixels,
    );

    if (info.format != ImageFormat.png || outputFormat != ImageFormat.png) {
      throw const UnsupportedMediaTypeException(
        'Pure-Dart fallback supports PNG only; build or install the Rust '
        'native library for JPEG and WebP support.',
      );
    }

    var img = _decodePng(input);
    img = _applyOrientation(img, rotate, flipHorizontal, flipVertical);

    final plan = _computePlan(
      img.width,
      img.height,
      targetWidth: targetWidth,
      targetHeight: targetHeight,
      fit: fit,
      withoutEnlargement: withoutEnlargement,
    );
    if (plan.dstW > maxTargetWidth || plan.dstH > maxTargetHeight) {
      throw const UnprocessableEntityException(
        'Requested target dimensions exceed configured maximum.',
      );
    }

    var resized =
        _resizeRgba(img, plan, nearest: filter == ResizeFilter.nearest);

    if (grayscale) {
      _applyGrayscaleInPlace(resized.pixels);
    }

    // Fresh PNG encoding naturally strips EXIF / ancillary metadata.
    final encoded = _encodePng(resized.width, resized.height, resized.pixels);
    return ResizedImageResult(
      bytes: encoded,
      width: resized.width,
      height: resized.height,
      format: ImageFormat.png,
    );
  }

  /// Resizes/transforms an image from a temporary file while enforcing [maxBytes].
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
    final bytes = _readFileBounded(filePath, maxBytes);
    return resizeBytes(
      bytes,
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
  }

  static Uint8List _readFileBounded(String filePath, int maxBytes) {
    final file = File(filePath);
    if (!file.existsSync()) {
      throw const HttpException(
        statusCode: HttpStatus.internalServerError,
        title: 'Internal Server Error',
        detail: 'Failed to read temporary image file.',
      );
    }
    final len = file.lengthSync();
    if (maxBytes > 0 && len > maxBytes) {
      throw PayloadTooLargeException(maxBytes);
    }
    return file.readAsBytesSync();
  }

  static ImageFormat? _detectFormat(Uint8List data) {
    if (data.length >= 8 &&
        data[0] == 137 &&
        data[1] == 80 &&
        data[2] == 78 &&
        data[3] == 71 &&
        data[4] == 13 &&
        data[5] == 10 &&
        data[6] == 26 &&
        data[7] == 10) {
      return ImageFormat.png;
    }
    if (data.length >= 3 &&
        data[0] == 0xFF &&
        data[1] == 0xD8 &&
        data[2] == 0xFF) {
      return ImageFormat.jpeg;
    }
    if (data.length >= 12 &&
        data[0] == 0x52 && // R
        data[1] == 0x49 && // I
        data[2] == 0x46 && // F
        data[3] == 0x46 && // F
        data[8] == 0x57 && // W
        data[9] == 0x45 && // E
        data[10] == 0x42 && // B
        data[11] == 0x50) {
      // P
      return ImageFormat.webp;
    }
    return null;
  }

  static (int, int) _readHeaderDimensions(Uint8List data, ImageFormat format) {
    if (format == ImageFormat.png) {
      if (data.length < 24) {
        throw const UnprocessableEntityException(
          'Corrupt or unreadable image header.',
        );
      }
      final bd = ByteData.sublistView(data);
      // Chunk 0 must be IHDR (bytes 12..16).
      if (data[12] != 73 ||
          data[13] != 72 ||
          data[14] != 68 ||
          data[15] != 82) {
        throw const UnprocessableEntityException(
          'Corrupt or unreadable image header.',
        );
      }
      final w = bd.getUint32(16, Endian.big);
      final h = bd.getUint32(20, Endian.big);
      return (w, h);
    }
    throw const UnsupportedMediaTypeException(
      'Pure-Dart fallback supports PNG only; build or install the Rust '
      'native library for JPEG and WebP support.',
    );
  }

  static _RgbaImage _decodePng(Uint8List data) {
    if (data.length < 33) {
      throw const UnprocessableEntityException(
          'Failed to decode image payload.');
    }
    final bd = ByteData.sublistView(data);
    final width = bd.getUint32(16, Endian.big);
    final height = bd.getUint32(20, Endian.big);
    final bitDepth = data[24];
    final colorType = data[25];
    final interlace = data[28];

    if (bitDepth != 8 || (colorType != 2 && colorType != 6) || interlace != 0) {
      throw const UnprocessableEntityException(
        'Pure-Dart PNG decoder supports 8-bit non-interlaced RGB/RGBA PNGs.',
      );
    }

    final idatBuilder = BytesBuilder(copy: false);
    var offset = 8;
    var foundIend = false;
    while (offset + 12 <= data.length) {
      final chunkLen = bd.getUint32(offset, Endian.big);
      final typeOffset = offset + 4;
      final dataStart = offset + 8;
      final dataEnd = dataStart + chunkLen;
      if (dataEnd + 4 > data.length) {
        throw const UnprocessableEntityException(
            'Failed to decode image payload.');
      }
      final isIdat = data[typeOffset] == 73 &&
          data[typeOffset + 1] == 68 &&
          data[typeOffset + 2] == 65 &&
          data[typeOffset + 3] == 84;
      final isIend = data[typeOffset] == 73 &&
          data[typeOffset + 1] == 69 &&
          data[typeOffset + 2] == 78 &&
          data[typeOffset + 3] == 68;
      if (isIdat) {
        idatBuilder.add(Uint8List.sublistView(data, dataStart, dataEnd));
      } else if (isIend) {
        foundIend = true;
        break;
      }
      offset = dataEnd + 4;
    }

    if (!foundIend) {
      throw const UnprocessableEntityException(
          'Failed to decode image payload.');
    }

    final List<int> raw;
    try {
      raw = zlib.decode(idatBuilder.takeBytes());
    } catch (_) {
      throw const UnprocessableEntityException(
          'Failed to decode image payload.');
    }

    final bpp = colorType == 6 ? 4 : 3;
    final stride = width * bpp;
    final expectedLen = height * (stride + 1);
    if (raw.length < expectedLen) {
      throw const UnprocessableEntityException(
          'Failed to decode image payload.');
    }

    final unfiltered = Uint8List(height * stride);
    for (var y = 0; y < height; y++) {
      final rowIn = y * (stride + 1);
      final filterType = raw[rowIn];
      final rowOut = y * stride;
      final prevOut = (y - 1) * stride;

      for (var x = 0; x < stride; x++) {
        final rawByte = raw[rowIn + 1 + x];
        final a = x >= bpp ? unfiltered[rowOut + x - bpp] : 0;
        final b = y > 0 ? unfiltered[prevOut + x] : 0;
        final c = (x >= bpp && y > 0) ? unfiltered[prevOut + x - bpp] : 0;

        final int recon;
        switch (filterType) {
          case 0:
            recon = rawByte;
          case 1:
            recon = (rawByte + a) & 0xFF;
          case 2:
            recon = (rawByte + b) & 0xFF;
          case 3:
            recon = (rawByte + ((a + b) >> 1)) & 0xFF;
          case 4:
            recon = (rawByte + _paeth(a, b, c)) & 0xFF;
          default:
            throw const UnprocessableEntityException(
              'Failed to decode image payload.',
            );
        }
        unfiltered[rowOut + x] = recon;
      }
    }

    if (bpp == 4) {
      return _RgbaImage(width, height, unfiltered);
    }

    // Expand RGB -> RGBA.
    final rgba = Uint8List(width * height * 4);
    for (var i = 0, j = 0; i < unfiltered.length; i += 3, j += 4) {
      rgba[j] = unfiltered[i];
      rgba[j + 1] = unfiltered[i + 1];
      rgba[j + 2] = unfiltered[i + 2];
      rgba[j + 3] = 255;
    }
    return _RgbaImage(width, height, rgba);
  }

  static int _paeth(int a, int b, int c) {
    final p = a + b - c;
    final pa = (p - a).abs();
    final pb = (p - b).abs();
    final pc = (p - c).abs();
    if (pa <= pb && pa <= pc) return a;
    if (pb <= pc) return b;
    return c;
  }

  static _RgbaImage _applyOrientation(
    _RgbaImage src,
    ImageRotation rotate,
    bool flipH,
    bool flipV,
  ) {
    var img = src;
    if (rotate != ImageRotation.none) {
      final dstW =
          (rotate == ImageRotation.cw90 || rotate == ImageRotation.cw270)
              ? img.height
              : img.width;
      final dstH =
          (rotate == ImageRotation.cw90 || rotate == ImageRotation.cw270)
              ? img.width
              : img.height;
      final out = Uint8List(dstW * dstH * 4);
      for (var y = 0; y < img.height; y++) {
        for (var x = 0; x < img.width; x++) {
          final int nx;
          final int ny;
          switch (rotate) {
            case ImageRotation.cw90:
              nx = img.height - 1 - y;
              ny = x;
            case ImageRotation.cw180:
              nx = img.width - 1 - x;
              ny = img.height - 1 - y;
            case ImageRotation.cw270:
              nx = y;
              ny = img.width - 1 - x;
            case ImageRotation.none:
              nx = x;
              ny = y;
          }
          final si = (y * img.width + x) * 4;
          final di = (ny * dstW + nx) * 4;
          out[di] = img.pixels[si];
          out[di + 1] = img.pixels[si + 1];
          out[di + 2] = img.pixels[si + 2];
          out[di + 3] = img.pixels[si + 3];
        }
      }
      img = _RgbaImage(dstW, dstH, out);
    }
    if (flipH) {
      final out = Uint8List(img.pixels.length);
      for (var y = 0; y < img.height; y++) {
        for (var x = 0; x < img.width; x++) {
          final si = (y * img.width + x) * 4;
          final di = (y * img.width + (img.width - 1 - x)) * 4;
          out[di] = img.pixels[si];
          out[di + 1] = img.pixels[si + 1];
          out[di + 2] = img.pixels[si + 2];
          out[di + 3] = img.pixels[si + 3];
        }
      }
      img = _RgbaImage(img.width, img.height, out);
    }
    if (flipV) {
      final out = Uint8List(img.pixels.length);
      for (var y = 0; y < img.height; y++) {
        final si = y * img.width * 4;
        final di = (img.height - 1 - y) * img.width * 4;
        out.setRange(di, di + img.width * 4, img.pixels, si);
      }
      img = _RgbaImage(img.width, img.height, out);
    }
    return img;
  }

  static _DartResizePlan _computePlan(
    int srcW,
    int srcH, {
    required int targetWidth,
    required int targetHeight,
    required ImageFit fit,
    required bool withoutEnlargement,
  }) {
    if (targetWidth == 0 && targetHeight == 0) {
      return _DartResizePlan(
          srcW, srcH, 0, 0, srcW.toDouble(), srcH.toDouble());
    }
    if (targetHeight == 0) {
      if (withoutEnlargement && srcW <= targetWidth) {
        return _DartResizePlan(
            srcW, srcH, 0, 0, srcW.toDouble(), srcH.toDouble());
      }
      final h = math.max(1, (srcH * targetWidth / srcW).round());
      return _DartResizePlan(
        math.max(1, targetWidth),
        h,
        0,
        0,
        srcW.toDouble(),
        srcH.toDouble(),
      );
    }
    if (targetWidth == 0) {
      if (withoutEnlargement && srcH <= targetHeight) {
        return _DartResizePlan(
            srcW, srcH, 0, 0, srcW.toDouble(), srcH.toDouble());
      }
      final w = math.max(1, (srcW * targetHeight / srcH).round());
      return _DartResizePlan(
        w,
        math.max(1, targetHeight),
        0,
        0,
        srcW.toDouble(),
        srcH.toDouble(),
      );
    }

    switch (fit) {
      case ImageFit.fill:
        final w =
            withoutEnlargement ? math.min(targetWidth, srcW) : targetWidth;
        final h =
            withoutEnlargement ? math.min(targetHeight, srcH) : targetHeight;
        return _DartResizePlan(
          math.max(1, w),
          math.max(1, h),
          0,
          0,
          srcW.toDouble(),
          srcH.toDouble(),
        );
      case ImageFit.contain:
        var scale = math.min(targetWidth / srcW, targetHeight / srcH);
        if (withoutEnlargement && scale > 1.0) {
          scale = 1.0;
        }
        return _DartResizePlan(
          math.max(1, (srcW * scale).round()),
          math.max(1, (srcH * scale).round()),
          0,
          0,
          srcW.toDouble(),
          srcH.toDouble(),
        );
      case ImageFit.cover:
        final dstW = math.max(
          1,
          withoutEnlargement ? math.min(targetWidth, srcW) : targetWidth,
        );
        final dstH = math.max(
          1,
          withoutEnlargement ? math.min(targetHeight, srcH) : targetHeight,
        );
        final srcAspect = srcW / srcH;
        final dstAspect = dstW / dstH;
        if ((srcAspect - dstAspect).abs() < 1e-6) {
          return _DartResizePlan(
            dstW,
            dstH,
            0,
            0,
            srcW.toDouble(),
            srcH.toDouble(),
          );
        } else if (srcAspect > dstAspect) {
          final cropW = (srcH * dstAspect).clamp(1.0, srcW.toDouble());
          final left = math.max(0.0, (srcW - cropW) / 2.0);
          return _DartResizePlan(dstW, dstH, left, 0, cropW, srcH.toDouble());
        } else {
          final cropH = (srcW / dstAspect).clamp(1.0, srcH.toDouble());
          final top = math.max(0.0, (srcH - cropH) / 2.0);
          return _DartResizePlan(dstW, dstH, 0, top, srcW.toDouble(), cropH);
        }
    }
  }

  static _RgbaImage _resizeRgba(
    _RgbaImage src,
    _DartResizePlan plan, {
    required bool nearest,
  }) {
    if (plan.dstW == src.width &&
        plan.dstH == src.height &&
        plan.cropX == 0 &&
        plan.cropY == 0 &&
        plan.cropW == src.width &&
        plan.cropH == src.height) {
      return src;
    }

    final dst = Uint8List(plan.dstW * plan.dstH * 4);
    final srcW = src.width;
    final srcH = src.height;
    final pixels = src.pixels;
    final scaleX = plan.cropW / plan.dstW;
    final scaleY = plan.cropH / plan.dstH;

    for (var dy = 0; dy < plan.dstH; dy++) {
      final sy = plan.cropY + (dy + 0.5) * scaleY - 0.5;
      final y0 = sy.floor().clamp(0, srcH - 1);
      final y1 = (y0 + 1).clamp(0, srcH - 1);
      final fy = nearest ? 0.0 : (sy - y0).clamp(0.0, 1.0);
      final row0 = y0 * srcW;
      final row1 = y1 * srcW;
      final dstRow = dy * plan.dstW;

      for (var dx = 0; dx < plan.dstW; dx++) {
        final sx = plan.cropX + (dx + 0.5) * scaleX - 0.5;
        final x0 = sx.floor().clamp(0, srcW - 1);
        final x1 = (x0 + 1).clamp(0, srcW - 1);
        final fx = nearest ? 0.0 : (sx - x0).clamp(0.0, 1.0);

        final i00 = (row0 + x0) * 4;
        final i10 = (row0 + x1) * 4;
        final i01 = (row1 + x0) * 4;
        final i11 = (row1 + x1) * 4;
        final di = (dstRow + dx) * 4;

        final w00 = (1.0 - fx) * (1.0 - fy);
        final w10 = fx * (1.0 - fy);
        final w01 = (1.0 - fx) * fy;
        final w11 = fx * fy;

        for (var c = 0; c < 4; c++) {
          final v = pixels[i00 + c] * w00 +
              pixels[i10 + c] * w10 +
              pixels[i01 + c] * w01 +
              pixels[i11 + c] * w11;
          dst[di + c] = v.round().clamp(0, 255);
        }
      }
    }

    return _RgbaImage(plan.dstW, plan.dstH, dst);
  }

  static void _applyGrayscaleInPlace(Uint8List rgba) {
    for (var i = 0; i < rgba.length; i += 4) {
      final lum =
          (0.299 * rgba[i] + 0.587 * rgba[i + 1] + 0.114 * rgba[i + 2]).round();
      rgba[i] = lum;
      rgba[i + 1] = lum;
      rgba[i + 2] = lum;
    }
  }

  static Uint8List _encodePng(int width, int height, Uint8List rgba) {
    final stride = width * 4;
    final raw = Uint8List(height * (stride + 1));
    for (var y = 0; y < height; y++) {
      final dst = y * (stride + 1);
      raw[dst] = 0; // Filter type 0 (None)
      raw.setRange(dst + 1, dst + 1 + stride, rgba, y * stride);
    }
    final idatData = Uint8List.fromList(zlib.encode(raw));

    final ihdr = ByteData(13)
      ..setUint32(0, width)
      ..setUint32(4, height)
      ..setUint8(8, 8) // bit depth
      ..setUint8(9, 6) // color type RGBA
      ..setUint8(10, 0)
      ..setUint8(11, 0)
      ..setUint8(12, 0);

    return (BytesBuilder(copy: false)
          ..add(const [137, 80, 78, 71, 13, 10, 26, 10])
          ..add(_pngChunk('IHDR', ihdr.buffer.asUint8List()))
          ..add(_pngChunk('IDAT', idatData))
          ..add(_pngChunk('IEND', Uint8List(0))))
        .takeBytes();
  }

  static Uint8List _pngChunk(String type, Uint8List data) {
    final typeBytes = Uint8List.fromList(type.codeUnits);
    final lenBytes = ByteData(4)..setUint32(0, data.length);
    final crcInput = BytesBuilder(copy: false)
      ..add(typeBytes)
      ..add(data);
    final crc = ByteData(4)..setUint32(0, _crc32(crcInput.takeBytes()));

    return (BytesBuilder(copy: false)
          ..add(lenBytes.buffer.asUint8List())
          ..add(typeBytes)
          ..add(data)
          ..add(crc.buffer.asUint8List()))
        .takeBytes();
  }

  static int _crc32(Uint8List data) {
    var crc = 0xFFFFFFFF;
    for (final byte in data) {
      crc ^= byte;
      for (var i = 0; i < 8; i++) {
        crc = (crc & 1) != 0 ? ((crc >>> 1) ^ 0xEDB88320) : (crc >>> 1);
      }
    }
    return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }
}

class _RgbaImage {
  const _RgbaImage(this.width, this.height, this.pixels);

  final int width;
  final int height;
  final Uint8List pixels;
}

class _DartResizePlan {
  const _DartResizePlan(
    this.dstW,
    this.dstH,
    this.cropX,
    this.cropY,
    this.cropW,
    this.cropH,
  );

  final int dstW;
  final int dstH;
  final double cropX;
  final double cropY;
  final double cropW;
  final double cropH;
}
