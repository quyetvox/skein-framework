import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Fetches prebuilt native plugin libraries declared in a `manifest.json` file
/// into `native/<platform>/`, verifying SHA-256 checksums before moving files
/// into place.
///
/// Usage:
///   dart run tool/fetch_native.dart [--manifest native/manifest.json]
///       [--platform macos-arm64] [--out native]
Future<void> main(List<String> args) async {
  var manifestPath = 'native/manifest.json';
  var outDir = 'native';
  String? platformOverride;

  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--manifest':
        if (i + 1 >= args.length) {
          _fail('Missing value for --manifest.');
        }
        manifestPath = args[++i];
      case '--platform':
        if (i + 1 >= args.length) {
          _fail('Missing value for --platform.');
        }
        platformOverride = args[++i];
      case '--out':
        if (i + 1 >= args.length) {
          _fail('Missing value for --out.');
        }
        outDir = args[++i];
      case '--help' || '-h':
        stdout.writeln(
          'Usage: dart run tool/fetch_native.dart '
          '[--manifest path] [--platform os-arch] [--out dir]',
        );
        return;
      default:
        _fail('Unknown argument: ${args[i]}');
    }
  }

  final manifestFile = File(manifestPath);
  if (!manifestFile.existsSync()) {
    _fail('Manifest file not found: $manifestPath');
  }

  final Object? decoded;
  try {
    decoded = jsonDecode(manifestFile.readAsStringSync());
  } on FormatException catch (e) {
    _fail('Invalid JSON in $manifestPath: ${e.message}');
  }

  if (decoded is! Map<String, Object?> || decoded['version'] != 1) {
    _fail(
        'Unsupported manifest format: expected {"version": 1, "plugins": ...}.');
  }
  final plugins = decoded['plugins'];
  if (plugins is! Map<String, Object?>) {
    _fail('Manifest missing "plugins" object.');
  }

  final platform = platformOverride ?? _detectPlatform();
  final prefix = '$platform/';
  var matched = 0;
  var downloaded = 0;
  var skipped = 0;

  final client = HttpClient();
  try {
    for (final pluginEntry in plugins.entries) {
      final pluginName = pluginEntry.key;
      final pluginData = pluginEntry.value;
      if (pluginData is! Map<String, Object?>) {
        _fail('Invalid plugin entry "$pluginName".');
      }
      final files = pluginData['files'];
      if (files is! Map<String, Object?>) {
        continue;
      }

      for (final fileEntry in files.entries) {
        final relPath = fileEntry.key;
        if (!relPath.startsWith(prefix)) {
          continue;
        }
        matched++;
        final meta = fileEntry.value;
        if (meta is! Map<String, Object?>) {
          _fail('Invalid file entry "$relPath" in plugin "$pluginName".');
        }
        final urlStr = meta['url'];
        final expectedSha = meta['sha256'];
        if (urlStr is! String || expectedSha is! String) {
          _fail('Entry "$relPath" must declare string "url" and "sha256".');
        }
        final normalizedExpected = expectedSha.trim().toLowerCase();
        final destFile = File('$outDir/$relPath');

        if (destFile.existsSync()) {
          final existingSha = _sha256Hex(destFile.readAsBytesSync());
          if (existingSha == normalizedExpected) {
            stdout.writeln('[skip] $relPath (SHA-256 verified)');
            skipped++;
            continue;
          }
          stdout.writeln('[update] $relPath (checksum changed)');
        }

        destFile.parent.createSync(recursive: true);
        final tempFile = File(
          '${destFile.path}.tmp.${pid}.${DateTime.now().microsecondsSinceEpoch}',
        );
        try {
          final uri = Uri.parse(urlStr);
          final bytes = await _fetchBytes(client, uri);
          tempFile.writeAsBytesSync(bytes, flush: true);

          final actualSha = _sha256Hex(bytes);
          if (actualSha != normalizedExpected) {
            _fail(
              'SHA-256 mismatch for $relPath:\n'
              '  expected: $normalizedExpected\n'
              '  actual:   $actualSha',
            );
          }

          if (destFile.existsSync()) {
            destFile.deleteSync();
          }
          tempFile.renameSync(destFile.path);
          stdout.writeln(
              '[ok] $relPath (${bytes.length} bytes, SHA-256 verified)');
          downloaded++;
        } finally {
          if (tempFile.existsSync()) {
            tempFile.deleteSync();
          }
        }
      }
    }
  } finally {
    client.close(force: true);
  }

  if (matched == 0) {
    _fail(
        'No prebuilt artifacts found for platform "$platform" in $manifestPath.');
  }
  stdout.writeln(
    'Done for $platform: $downloaded downloaded, $skipped skipped ($matched total).',
  );
}

Future<Uint8List> _fetchBytes(HttpClient client, Uri uri) async {
  if (uri.scheme == 'file') {
    final source = File.fromUri(uri);
    if (!source.existsSync()) {
      _fail('Local source file not found: ${source.path}');
    }
    return source.readAsBytesSync();
  }
  if (uri.scheme != 'http' && uri.scheme != 'https') {
    _fail('Unsupported URL scheme "${uri.scheme}" for $uri.');
  }

  final req = await client.getUrl(uri);
  final resp = await req.close();
  if (resp.statusCode < 200 || resp.statusCode >= 300) {
    _fail('HTTP ${resp.statusCode} fetching $uri.');
  }
  final builder = BytesBuilder(copy: false);
  await for (final chunk in resp) {
    builder.add(chunk);
  }
  return builder.takeBytes();
}

String _detectPlatform() {
  final os = Platform.operatingSystem;
  final version = Platform.version.toLowerCase();
  String arch = 'unknown';
  if (version.contains('arm64') || version.contains('aarch64')) {
    arch = 'arm64';
  } else if (version.contains('x64') ||
      version.contains('x86_64') ||
      version.contains('amd64')) {
    arch = 'x64';
  } else {
    final proc =
        Platform.environment['PROCESSOR_ARCHITECTURE']?.toLowerCase() ?? '';
    if (proc.contains('arm64') || proc.contains('aarch64')) {
      arch = 'arm64';
    } else if (proc.contains('amd64') ||
        proc.contains('x64') ||
        proc.contains('x86_64')) {
      arch = 'x64';
    }
  }
  return '$os-$arch';
}

Never _fail(String message) {
  stderr.writeln('Error: $message');
  exit(1);
}

// Compact FIPS 180-4 SHA-256 (keeps this CLI script standalone with zero deps).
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

int _rotr(int x, int n) => ((x >>> n) | (x << (32 - n))) & 0xFFFFFFFF;

String _sha256Hex(Uint8List data) {
  final bitLen = data.length * 8;
  final padLen = ((56 - (data.length + 1) % 64) + 64) % 64;
  final totalLen = data.length + 1 + padLen + 8;
  final buf = Uint8List(totalLen)..setRange(0, data.length, data);
  buf[data.length] = 0x80;
  final view = ByteData.sublistView(buf);
  view.setUint64(totalLen - 8, bitLen, Endian.big);

  var h0 = 0x6a09e667;
  var h1 = 0xbb67ae85;
  var h2 = 0x3c6ef372;
  var h3 = 0xa54ff53a;
  var h4 = 0x510e527f;
  var h5 = 0x9b05688c;
  var h6 = 0x1f83d9ab;
  var h7 = 0x5be0cd19;

  final w = Uint32List(64);
  for (var offset = 0; offset < totalLen; offset += 64) {
    for (var i = 0; i < 16; i++) {
      w[i] = view.getUint32(offset + i * 4, Endian.big);
    }
    for (var i = 16; i < 64; i++) {
      final s0 = _rotr(w[i - 15], 7) ^ _rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3);
      final s1 = _rotr(w[i - 2], 17) ^ _rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xFFFFFFFF;
    }

    var a = h0, b = h1, c = h2, d = h3, e = h4, f = h5, g = h6, h = h7;
    for (var i = 0; i < 64; i++) {
      final s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
      final ch = (e & f) ^ ((~e & 0xFFFFFFFF) & g);
      final temp1 = (h + s1 + ch + _k[i] + w[i]) & 0xFFFFFFFF;
      final s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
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

  final out = StringBuffer();
  for (final word in <int>[h0, h1, h2, h3, h4, h5, h6, h7]) {
    out.write(word.toRadixString(16).padLeft(8, '0'));
  }
  return out.toString();
}
