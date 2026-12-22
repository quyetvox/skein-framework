import 'dart:typed_data';

/// Metadata describing a stored object.
class StoredObjectInfo {
  /// Creates a [StoredObjectInfo].
  const StoredObjectInfo({
    required this.key,
    required this.sizeBytes,
    this.contentType,
  });

  /// Validated logical object key.
  final String key;

  /// Payload size in bytes.
  final int sizeBytes;

  /// Optional MIME content type.
  final String? contentType;
}

/// Stored object payload returned by [ObjectStorage.get].
class StoredObject {
  /// Creates a [StoredObject].
  const StoredObject({
    required this.info,
    required this.bytes,
  });

  /// Object metadata.
  final StoredObjectInfo info;

  /// Raw object bytes.
  final Uint8List bytes;
}

/// Port interface implemented by a concrete object storage backend (S3, R2,
/// MinIO, GCS) or [LocalDiskStorage].
abstract interface class ObjectStorage {
  /// Stores [bytes] under [key], enforcing size and content-type rules.
  Future<StoredObjectInfo> put(
    String key,
    Uint8List bytes, {
    String? contentType,
  });

  /// Retrieves the object stored under [key], or `null` if not found.
  Future<StoredObject?> get(String key);

  /// Deletes the object stored under [key], returning `true` if it existed.
  Future<bool> delete(String key);

  /// Checks whether [key] exists in storage.
  Future<bool> exists(String key);

  /// Releases underlying resources.
  Future<void> close();
}

final RegExp _safeKeyPattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._/\-]*$');

/// Validates a logical object key, rejecting empty keys, leading slashes,
/// backslashes, NUL bytes, and `..` path-traversal segments.
String validateObjectKey(String key) {
  if (key.isEmpty ||
      key.length > 512 ||
      key.startsWith('/') ||
      key.contains('\\') ||
      key.contains('\u0000') ||
      !_safeKeyPattern.hasMatch(key)) {
    throw ArgumentError.value(key, 'key', 'Invalid storage object key.');
  }
  final segments = key.split('/');
  for (final seg in segments) {
    if (seg.isEmpty || seg == '.' || seg == '..') {
      throw ArgumentError.value(
        key,
        'key',
        'Object key must not contain traversal or empty segments.',
      );
    }
  }
  return key;
}
