import 'dart:io';
import 'dart:typed_data';

import 'storage.dart';

/// Real filesystem-backed [ObjectStorage] adapter with strict path-traversal
/// protection, payload size limits, and optional MIME allowlist enforcement.
class LocalDiskStorage implements ObjectStorage {
  /// Creates a [LocalDiskStorage] rooted at [rootDirectory].
  LocalDiskStorage(
    this.rootDirectory, {
    this.maxFileBytes = 10 * 1024 * 1024,
    Set<String>? allowedContentTypes,
  }) : allowedContentTypes = allowedContentTypes == null
            ? null
            : Set.unmodifiable(
                allowedContentTypes.map((e) => e.toLowerCase()),
              ) {
    if (maxFileBytes < 1) {
      throw ArgumentError.value(maxFileBytes, 'maxFileBytes', 'Must be >= 1.');
    }
  }

  /// Root directory on disk where objects are stored.
  final Directory rootDirectory;

  /// Hard upper bound for a single stored object in bytes.
  final int maxFileBytes;

  /// Optional allowlist of lowercase MIME types (for example `image/png`).
  final Set<String>? allowedContentTypes;

  bool _closed = false;

  File _resolveFile(String key) {
    final safeKey = validateObjectKey(key);
    final rootPath = rootDirectory.absolute.uri.toFilePath();
    final normalizedRoot = rootPath.endsWith(Platform.pathSeparator)
        ? rootPath
        : '$rootPath${Platform.pathSeparator}';
    final target = File(
        '$normalizedRoot${safeKey.replaceAll('/', Platform.pathSeparator)}');
    final resolvedTarget = target.absolute.uri.toFilePath();
    if (!resolvedTarget.startsWith(normalizedRoot)) {
      throw ArgumentError.value(
          key, 'key', 'Resolved path escapes storage root.');
    }
    return target;
  }

  @override
  Future<StoredObjectInfo> put(
    String key,
    Uint8List bytes, {
    String? contentType,
  }) async {
    _ensureOpen();
    if (bytes.length > maxFileBytes) {
      throw ArgumentError.value(
        bytes.length,
        'bytes.length',
        'Object exceeds maxFileBytes ($maxFileBytes).',
      );
    }
    final normalizedType = contentType?.split(';').first.trim().toLowerCase();
    if (allowedContentTypes != null) {
      if (normalizedType == null ||
          !allowedContentTypes!.contains(normalizedType)) {
        throw ArgumentError.value(
          contentType,
          'contentType',
          'Content type is not in allowedContentTypes.',
        );
      }
    }

    final file = _resolveFile(key);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);

    return StoredObjectInfo(
      key: key,
      sizeBytes: bytes.length,
      contentType: normalizedType,
    );
  }

  @override
  Future<StoredObject?> get(String key) async {
    _ensureOpen();
    final file = _resolveFile(key);
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    return StoredObject(
      info: StoredObjectInfo(key: key, sizeBytes: bytes.length),
      bytes: bytes,
    );
  }

  @override
  Future<bool> delete(String key) async {
    _ensureOpen();
    final file = _resolveFile(key);
    if (!await file.exists()) return false;
    await file.delete();
    return true;
  }

  @override
  Future<bool> exists(String key) async {
    _ensureOpen();
    return _resolveFile(key).exists();
  }

  @override
  Future<void> close() async {
    _closed = true;
  }

  void _ensureOpen() {
    if (_closed) {
      throw StateError('LocalDiskStorage is closed.');
    }
  }
}
