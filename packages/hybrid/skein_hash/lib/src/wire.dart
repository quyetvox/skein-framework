import 'dart:typed_data';

import '../tasks.dart';
import 'config.dart';

/// Base error thrown when decoding a failed `skein_hash` wire response.
sealed class HashError implements Exception {
  /// Creates a [HashError].
  const HashError(this.code, this.message);

  /// Machine-readable wire error code (for example `'limit_exceeded'`).
  final String code;

  /// Human-readable diagnostic message.
  final String message;

  /// Reconstructs a typed [HashError] from a wire error map.
  factory HashError.fromWire(Map<String, Object?> wire) {
    final code = wire['error']?.toString() ?? 'unknown_error';
    final message = wire['message']?.toString() ?? 'Hash task failed.';
    return switch (code) {
      'version_mismatch' => HashVersionMismatch(message),
      'invalid_input' => HashInvalidInput(message),
      'limit_exceeded' => HashLimitExceeded(message),
      _ => UnknownHashError(code, message),
    };
  }

  @override
  String toString() => '$runtimeType($code): $message';
}

/// Thrown when the task wire contract version does not match [hashWireVersion].
final class HashVersionMismatch extends HashError {
  /// Creates a [HashVersionMismatch].
  const HashVersionMismatch(String message)
      : super('version_mismatch', message);
}

/// Thrown when task input fields are missing or have invalid types.
final class HashInvalidInput extends HashError {
  /// Creates a [HashInvalidInput].
  const HashInvalidInput(String message) : super('invalid_input', message);
}

/// Thrown when input bytes or iteration count exceed configured limits.
final class HashLimitExceeded extends HashError {
  /// Creates a [HashLimitExceeded].
  const HashLimitExceeded(String message) : super('limit_exceeded', message);
}

/// Fallback error for unrecognized wire error codes.
final class UnknownHashError extends HashError {
  /// Creates an [UnknownHashError].
  const UnknownHashError(super.code, super.message);
}

/// Typed input DTO for [sha256DigestTask].
class Sha256Job {
  /// Creates a [Sha256Job].
  const Sha256Job({
    required this.bytes,
    this.config,
  });

  /// Raw bytes to digest.
  final Uint8List bytes;

  /// Optional [HashConfig] providing `maxInputBytes`.
  final HashConfig? config;

  /// Encodes this job into a SendPort-safe versioned wire map.
  Map<String, Object?> toWire() => <String, Object?>{
        'v': hashWireVersion,
        'bytes': bytes,
        if (config != null) 'maxInputBytes': config!.maxInputBytes,
      };
}

/// Typed input DTO for [pbkdf2HashTask].
class Pbkdf2Job {
  /// Creates a [Pbkdf2Job].
  const Pbkdf2Job({
    required this.password,
    required this.salt,
    this.iterations,
    this.config,
  });

  /// Secret passphrase to derive a key from.
  final String password;

  /// Salt string.
  final String salt;

  /// Iteration count (defaults to `config?.defaultIterations ?? 10000`).
  final int? iterations;

  /// Optional [HashConfig] providing `defaultIterations` and `maxIterations`.
  final HashConfig? config;

  /// Encodes this job into a SendPort-safe versioned wire map.
  Map<String, Object?> toWire() {
    final effectiveConfig = config ?? const HashConfig();
    return <String, Object?>{
      'v': hashWireVersion,
      'password': password,
      'salt': salt,
      'iterations': iterations ?? effectiveConfig.defaultIterations,
      'maxIterations': effectiveConfig.maxIterations,
    };
  }
}

/// Typed output DTO for [sha256DigestTask] and [pbkdf2HashTask].
class DigestResult {
  /// Creates a [DigestResult].
  const DigestResult({
    required this.algorithm,
    required this.hex,
    this.bytesLen,
    this.iterations,
  });

  /// Algorithm identifier (`'sha256'` or `'pbkdf2-sha256'`).
  final String algorithm;

  /// Lowercase hexadecimal digest string.
  final String hex;

  /// Input length in bytes (present for SHA-256 responses).
  final int? bytesLen;

  /// Iteration count used (present for PBKDF2 responses).
  final int? iterations;

  /// Decodes a wire map returned by [sha256DigestTask] or [pbkdf2HashTask].
  ///
  /// Throws [HashError] if the wire version mismatches or the map contains an
  /// `'error'` field.
  factory DigestResult.fromWire(Map<String, Object?> wire) {
    if (wire['v'] != hashWireVersion) {
      throw const HashVersionMismatch('Unsupported skein_hash wire version.');
    }
    if (wire['error'] != null) {
      throw HashError.fromWire(wire);
    }
    final algorithm = wire['algorithm'];
    final hex = wire['hex'];
    if (algorithm is! String || hex is! String) {
      throw const HashInvalidInput(
        'Expected string "algorithm" and "hex" fields in digest response.',
      );
    }
    return DigestResult(
      algorithm: algorithm,
      hex: hex,
      bytesLen: wire['bytesLen'] is int ? wire['bytesLen']! as int : null,
      iterations: wire['iterations'] is int ? wire['iterations']! as int : null,
    );
  }

  /// Serializes this result to a JSON-encodable map.
  Map<String, Object?> toJson() => <String, Object?>{
        'algorithm': algorithm,
        'hex': hex,
        if (bytesLen != null) 'bytesLen': bytesLen,
        if (iterations != null) 'iterations': iterations,
      };
}
