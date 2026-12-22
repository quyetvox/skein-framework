import 'dart:typed_data';

// Pure Dart FIPS 180-4 SHA-256, RFC 2104 HMAC-SHA256, and RFC 2898 PBKDF2.
// Zero external dependencies; safe to invoke inside any Dart isolate.

const List<int> _k = <int>[
  0x428a2f98,
  0x71374491,
  0xb5c0fbcf,
  0xe9b5dba5,
  0x3956c25b,
  0x59f111f1,
  0x923f82a4,
  0xab1c5ed5,
  0xd807aa98,
  0x12835b01,
  0x243185be,
  0x550c7dc3,
  0x72be5d74,
  0x80deb1fe,
  0x9bdc06a7,
  0xc19bf174,
  0xe49b69c1,
  0xefbe4786,
  0x0fc19dc6,
  0x240ca1cc,
  0x2de92c6f,
  0x4a7484aa,
  0x5cb0a9dc,
  0x76f988da,
  0x983e5152,
  0xa831c66d,
  0xb00327c8,
  0xbf597fc7,
  0xc6e00bf3,
  0xd5a79147,
  0x06ca6351,
  0x14292967,
  0x27b70a85,
  0x2e1b2138,
  0x4d2c6dfc,
  0x53380d13,
  0x650a7354,
  0x766a0abb,
  0x81c2c92e,
  0x92722c85,
  0xa2bfe8a1,
  0xa81a664b,
  0xc24b8b70,
  0xc76c51a3,
  0xd192e819,
  0xd6990624,
  0xf40e3585,
  0x106aa070,
  0x19a4c116,
  0x1e376c08,
  0x2748774c,
  0x34b0bcb5,
  0x391c0cb3,
  0x4ed8aa4a,
  0x5b9cca4f,
  0x682e6ff3,
  0x748f82ee,
  0x78a5636f,
  0x84c87814,
  0x8cc70208,
  0x90befffa,
  0xa4506ceb,
  0xbef9a3f7,
  0xc67178f2,
];

int _rotr32(int x, int n) => ((x >>> n) | (x << (32 - n))) & 0xFFFFFFFF;

/// Computes a SHA-256 digest (32 bytes) for [input].
Uint8List sha256Bytes(Uint8List input) {
  final bitLen = input.length * 8;
  final padLen = ((56 - (input.length + 1) % 64) + 64) % 64;
  final totalLen = input.length + 1 + padLen + 8;
  final padded = Uint8List(totalLen);
  padded.setRange(0, input.length, input);
  padded[input.length] = 0x80;

  final lenData = ByteData.sublistView(padded, totalLen - 8, totalLen);
  lenData.setUint32(0, (bitLen ~/ 0x100000000) & 0xFFFFFFFF);
  lenData.setUint32(4, bitLen & 0xFFFFFFFF);

  var h0 = 0x6a09e667;
  var h1 = 0xbb67ae85;
  var h2 = 0x3c6ef372;
  var h3 = 0xa54ff53a;
  var h4 = 0x510e527f;
  var h5 = 0x9b05688c;
  var h6 = 0x1f83d9ab;
  var h7 = 0x5be0cd19;

  final w = Uint32List(64);
  final view = ByteData.sublistView(padded);

  for (var offset = 0; offset < totalLen; offset += 64) {
    for (var i = 0; i < 16; i++) {
      w[i] = view.getUint32(offset + i * 4);
    }
    for (var i = 16; i < 64; i++) {
      final s0 =
          _rotr32(w[i - 15], 7) ^ _rotr32(w[i - 15], 18) ^ (w[i - 15] >>> 3);
      final s1 =
          _rotr32(w[i - 2], 17) ^ _rotr32(w[i - 2], 19) ^ (w[i - 2] >>> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xFFFFFFFF;
    }

    var a = h0;
    var b = h1;
    var c = h2;
    var d = h3;
    var e = h4;
    var f = h5;
    var g = h6;
    var h = h7;

    for (var i = 0; i < 64; i++) {
      final s1 = _rotr32(e, 6) ^ _rotr32(e, 11) ^ _rotr32(e, 25);
      final ch = (e & f) ^ ((~e & 0xFFFFFFFF) & g);
      final temp1 = (h + s1 + ch + _k[i] + w[i]) & 0xFFFFFFFF;
      final s0 = _rotr32(a, 2) ^ _rotr32(a, 13) ^ _rotr32(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final temp2 = (s0 + maj) & 0xFFFFFFFF;

      h = g;
      g = f;
      f = e;
      e = (d + temp1) & 0xFFFFFFFF;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) & 0xFFFFFFFF;
    }

    h0 = (h0 + a) & 0xFFFFFFFF;
    h1 = (h1 + b) & 0xFFFFFFFF;
    h2 = (h2 + c) & 0xFFFFFFFF;
    h3 = (h3 + d) & 0xFFFFFFFF;
    h4 = (h4 + e) & 0xFFFFFFFF;
    h5 = (h5 + f) & 0xFFFFFFFF;
    h6 = (h6 + g) & 0xFFFFFFFF;
    h7 = (h7 + h) & 0xFFFFFFFF;
  }

  final out = Uint8List(32);
  final outData = ByteData.sublistView(out);
  outData.setUint32(0, h0);
  outData.setUint32(4, h1);
  outData.setUint32(8, h2);
  outData.setUint32(12, h3);
  outData.setUint32(16, h4);
  outData.setUint32(20, h5);
  outData.setUint32(24, h6);
  outData.setUint32(28, h7);
  return out;
}

/// Computes HMAC-SHA256 (32 bytes).
Uint8List hmacSha256Bytes(Uint8List key, Uint8List message) {
  const blockSize = 64;
  final normalizedKey = Uint8List(blockSize);
  if (key.length > blockSize) {
    normalizedKey.setRange(0, 32, sha256Bytes(key));
  } else {
    normalizedKey.setRange(0, key.length, key);
  }

  final inner = Uint8List(blockSize + message.length);
  final outer = Uint8List(blockSize + 32);
  for (var i = 0; i < blockSize; i++) {
    inner[i] = normalizedKey[i] ^ 0x36;
    outer[i] = normalizedKey[i] ^ 0x5c;
  }
  inner.setRange(blockSize, inner.length, message);
  final innerHash = sha256Bytes(inner);
  outer.setRange(blockSize, outer.length, innerHash);
  return sha256Bytes(outer);
}

/// Computes PBKDF2-HMAC-SHA256 producing a single 32-byte derived key block.
Uint8List pbkdf2Sha256Bytes({
  required Uint8List password,
  required Uint8List salt,
  required int iterations,
}) {
  final block1 = Uint8List(salt.length + 4);
  block1.setRange(0, salt.length, salt);
  block1[salt.length + 3] = 1; // big-endian block index 1

  var u = hmacSha256Bytes(password, block1);
  final result = Uint8List.fromList(u);

  for (var i = 1; i < iterations; i++) {
    u = hmacSha256Bytes(password, u);
    for (var j = 0; j < 32; j++) {
      result[j] ^= u[j];
    }
  }
  return result;
}

/// Lowercase hexadecimal encoding for [bytes].
String bytesToHex(Uint8List bytes) {
  const digits = '0123456789abcdef';
  final out = StringBuffer();
  for (final b in bytes) {
    out.write(digits[(b >>> 4) & 0x0F]);
    out.write(digits[b & 0x0F]);
  }
  return out.toString();
}
