import 'dart:convert';
import 'dart:typed_data';

import 'src/sha256.dart';

/// Current wire contract version for `skein_hash` tasks.
const int hashWireVersion = 1;

/// Pure top-level task computing a SHA-256 hex digest from a versioned wire map.
///
/// Input: `{'v': 1, 'bytes': Uint8List, 'maxInputBytes': int?}`
/// Output: `{'v': 1, 'algorithm': 'sha256', 'hex': String, 'bytesLen': int}`
///   or `{'v': 1, 'error': String, 'message': String}`.
Map<String, Object?> sha256DigestTask(Map<String, Object?> wire) {
  if (wire['v'] != hashWireVersion) {
    return const <String, Object?>{
      'v': hashWireVersion,
      'error': 'version_mismatch',
      'message': 'Unsupported skein_hash wire version.',
    };
  }
  final bytes = wire['bytes'];
  if (bytes is! Uint8List) {
    return const <String, Object?>{
      'v': hashWireVersion,
      'error': 'invalid_input',
      'message': 'Expected Uint8List under key "bytes".',
    };
  }
  final maxBytes = wire['maxInputBytes'];
  if (maxBytes is int && bytes.length > maxBytes) {
    return <String, Object?>{
      'v': hashWireVersion,
      'error': 'limit_exceeded',
      'message': 'Input exceeds maxInputBytes ($maxBytes).',
    };
  }
  return <String, Object?>{
    'v': hashWireVersion,
    'algorithm': 'sha256',
    'hex': bytesToHex(sha256Bytes(bytes)),
    'bytesLen': bytes.length,
  };
}

/// Pure top-level CPU-bound task computing PBKDF2-HMAC-SHA256 from a wire map.
///
/// Input: `{'v': 1, 'password': String, 'salt': String, 'iterations': int, 'maxIterations': int}`
/// Output: `{'v': 1, 'algorithm': 'pbkdf2-sha256', 'hex': String, 'iterations': int}`
///   or `{'v': 1, 'error': String, 'message': String}`.
Map<String, Object?> pbkdf2HashTask(Map<String, Object?> wire) {
  if (wire['v'] != hashWireVersion) {
    return const <String, Object?>{
      'v': hashWireVersion,
      'error': 'version_mismatch',
      'message': 'Unsupported skein_hash wire version.',
    };
  }
  final password = wire['password'];
  final salt = wire['salt'];
  final iterations = wire['iterations'];
  final maxIterations = wire['maxIterations'] as int? ?? 500000;

  if (password is! String || password.isEmpty) {
    return const <String, Object?>{
      'v': hashWireVersion,
      'error': 'invalid_input',
      'message': 'Password must be a non-empty string.',
    };
  }
  if (salt is! String || salt.isEmpty) {
    return const <String, Object?>{
      'v': hashWireVersion,
      'error': 'invalid_input',
      'message': 'Salt must be a non-empty string.',
    };
  }
  if (iterations is! int || iterations < 1 || iterations > maxIterations) {
    return <String, Object?>{
      'v': hashWireVersion,
      'error': 'limit_exceeded',
      'message': 'Iterations must be in [1, $maxIterations].',
    };
  }

  final derived = pbkdf2Sha256Bytes(
    password: Uint8List.fromList(utf8.encode(password)),
    salt: Uint8List.fromList(utf8.encode(salt)),
    iterations: iterations,
  );
  return <String, Object?>{
    'v': hashWireVersion,
    'algorithm': 'pbkdf2-sha256',
    'hex': bytesToHex(derived),
    'iterations': iterations,
  };
}
