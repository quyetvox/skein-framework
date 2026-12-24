import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Builds and stages prebuilt Rust native libraries (`.so`/`.dylib`/`.dll`)
/// directly inside each package's `lib/src/native/<platform>/` directory with
/// deterministic SHA-256 input caching.
///
/// If a package's Rust sources, `Cargo.toml`/`Cargo.lock`, target triple,
/// `RUSTFLAGS`, and `rustc` version have not changed since the last staged
/// build, `cargo build` is skipped automatically.
///
/// Usage:
///   dart run tool/build_native.dart [--package skein_image] [--platform macos-arm64]
///       [--target aarch64-apple-darwin] [--force] [--check-only]
///   dart run tool/build_native.dart --path path/to/my_plugin [--lib-name my_plugin]
///
/// Framework packages (`skein`, `skein_image`, `skein_doc`) delete
/// `native/target/` after staging to save disk space. Custom packages passed
/// via `--path` keep `native/target/` intact for incremental rebuilds.
final class NativePackageSpec {
  const NativePackageSpec({
    required this.packageName,
    required this.packageDir,
    required this.cargoLibName,
    required this.outputLibName,
    this.isFramework = true,
    this.abi = 1,
  });

  final String packageName;
  final String packageDir;
  final String cargoLibName;
  final String outputLibName;
  final bool isFramework;
  final int abi;
}

const List<NativePackageSpec> kNativePackages = <NativePackageSpec>[
  NativePackageSpec(
    packageName: 'skein',
    packageDir: 'packages/core/skein',
    cargoLibName: 'skein_runtime',
    outputLibName: 'skein_runtime',
  ),
  NativePackageSpec(
    packageName: 'skein_image',
    packageDir: 'packages/hybrid/skein_image',
    cargoLibName: 'skein_image_native',
    outputLibName: 'skein_image',
  ),
  NativePackageSpec(
    packageName: 'skein_doc',
    packageDir: 'packages/hybrid/skein_doc',
    cargoLibName: 'skein_doc',
    outputLibName: 'skein_doc',
  ),
];

Future<void> main(List<String> args) async {
  String? packageFilter;
  String? customPath;
  String? customLibName;
  String? platformOverride;
  String? targetTriple;
  var force = false;
  var checkOnly = false;
  var useLocked = true;

  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--package':
        if (i + 1 >= args.length) _fail('Missing value for --package.');
        packageFilter = args[++i];
      case '--path':
        if (i + 1 >= args.length) _fail('Missing value for --path.');
        customPath = args[++i];
      case '--lib-name':
        if (i + 1 >= args.length) _fail('Missing value for --lib-name.');
        customLibName = args[++i];
      case '--platform':
        if (i + 1 >= args.length) _fail('Missing value for --platform.');
        platformOverride = args[++i];
      case '--target':
        if (i + 1 >= args.length) _fail('Missing value for --target.');
        targetTriple = args[++i];
      case '--force':
        force = true;
      case '--check-only':
        checkOnly = true;
      case '--unlocked':
        useLocked = false;
      case '--help' || '-h':
        stdout.writeln(
          'Usage: dart run tool/build_native.dart '
          '[--package name | --path dir [--lib-name name]] '
          '[--platform os-arch] [--target rust-triple] '
          '[--force] [--check-only] [--unlocked]\n'
          'Note: Framework packages delete native/target/ after staging; '
          'custom --path packages keep native/target/.',
        );
        return;
      default:
        _fail('Unknown argument: ${args[i]}');
    }
  }

  if (packageFilter != null && customPath != null) {
    _fail('Cannot use --package and --path together.');
  }
  if (customLibName != null && customPath == null) {
    _fail('--lib-name can only be used with --path.');
  }

  final platform = platformOverride ?? _detectPlatform();
  final List<NativePackageSpec> targets;
  if (customPath != null) {
    targets = <NativePackageSpec>[
      _resolveCustomPackageSpec(customPath, outputLibOverride: customLibName),
    ];
  } else if (packageFilter == null) {
    targets = kNativePackages;
  } else {
    targets =
        kNativePackages.where((p) => p.packageName == packageFilter).toList();
    if (targets.isEmpty) {
      _fail(
        'Unknown package "$packageFilter". Known: '
        '${kNativePackages.map((p) => p.packageName).join(', ')}.',
      );
    }
  }

  final rustcVersion = _runCapture('rustc', const ['--version']) ?? 'unknown';
  var built = 0;
  var skipped = 0;

  for (final spec in targets) {
    final nativeDir = Directory('${spec.packageDir}/native');
    if (!nativeDir.existsSync()) {
      _fail('Rust crate directory not found: ${nativeDir.path}');
    }
    final outFileName = _libFileName(spec.outputLibName, platform);
    final cargoFileName = _libFileName(spec.cargoLibName, platform);
    final stageDir = Directory('${spec.packageDir}/lib/src/native/$platform');
    final stagedFile = File('${stageDir.path}/$outFileName');
    final cacheFile = File('${stageDir.path}/.${spec.outputLibName}.sha256');

    final fingerprint = _computeSourceFingerprint(
      nativeDir,
      targetTriple: targetTriple ?? 'host',
      rustcVersion: rustcVersion,
      rustFlags: Platform.environment['RUSTFLAGS'] ?? '',
    );

    final cachedHash =
        cacheFile.existsSync() ? cacheFile.readAsStringSync().trim() : '';
    if (!force && stagedFile.existsSync() && cachedHash == fingerprint) {
      stdout.writeln(
        '[skip] ${spec.packageName} ($platform) unchanged (cache hit)',
      );
      skipped++;
      continue;
    }

    if (checkOnly) {
      stdout.writeln('[stale] ${spec.packageName} ($platform) needs rebuild');
      continue;
    }

    stdout.writeln('[build] ${spec.packageName} ($platform)...');
    final cargoArgs = <String>[
      'build',
      '--release',
      if (useLocked && File('${nativeDir.path}/Cargo.lock').existsSync())
        '--locked',
      if (targetTriple != null) ...['--target', targetTriple],
    ];
    final result = await Process.run(
      'cargo',
      cargoArgs,
      workingDirectory: nativeDir.path,
    );
    if (result.exitCode != 0) {
      stderr.write(result.stdout);
      stderr.write(result.stderr);
      _fail('cargo build failed for ${spec.packageName}.');
    }

    final builtPath = targetTriple != null
        ? '${nativeDir.path}/target/$targetTriple/release/$cargoFileName'
        : '${nativeDir.path}/target/release/$cargoFileName';
    final builtFile = File(builtPath);
    if (!builtFile.existsSync()) {
      _fail('Expected built library not found at $builtPath');
    }

    stageDir.createSync(recursive: true);
    builtFile.copySync(stagedFile.path);
    cacheFile.writeAsStringSync('$fingerprint\n', flush: true);

    final binarySha = _sha256Hex(stagedFile.readAsBytesSync());
    _updateManifest(spec, platform, outFileName, binarySha);

    stdout.writeln(
      '[ok] ${spec.packageName} -> ${stagedFile.path} '
      '(${stagedFile.lengthSync()} bytes, sha256=${binarySha.substring(0, 12)}...)',
    );
    if (spec.isFramework) {
      final targetDir = Directory('${nativeDir.path}/target');
      if (targetDir.existsSync()) {
        targetDir.deleteSync(recursive: true);
        stdout.writeln('[clean] ${spec.packageName} removed ${targetDir.path}');
      }
    }
    built++;
  }

  stdout.writeln(
    'Done for $platform: $built built, $skipped skipped (${targets.length} total).',
  );
}

NativePackageSpec _resolveCustomPackageSpec(
  String rawPath, {
  String? outputLibOverride,
}) {
  final dir = rawPath.endsWith('/') && rawPath.length > 1
      ? rawPath.substring(0, rawPath.length - 1)
      : rawPath;
  final cargoToml = File('$dir/native/Cargo.toml');
  if (!cargoToml.existsSync()) {
    _fail('Cargo.toml not found at ${cargoToml.path}');
  }
  final cargoLibName = _readCargoLibName(cargoToml);
  if (cargoLibName == null || cargoLibName.isEmpty) {
    _fail('Could not determine library name from ${cargoToml.path}');
  }
  final pubspec = File('$dir/pubspec.yaml');
  final packageName =
      _readPubspecName(pubspec) ?? dir.split(RegExp(r'[/\\]')).last;
  return NativePackageSpec(
    packageName: packageName,
    packageDir: dir,
    cargoLibName: cargoLibName,
    outputLibName: outputLibOverride ?? cargoLibName,
    isFramework: false,
  );
}

String? _readCargoLibName(File cargoToml) {
  String? section;
  String? libName;
  String? pkgName;
  for (final raw in cargoToml.readAsLinesSync()) {
    final line = raw.split('#').first.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('[') && line.endsWith(']')) {
      section = line.substring(1, line.length - 1).trim();
      continue;
    }
    final match = RegExp(r'^name\s*=\s*"([^"]+)"').firstMatch(line);
    if (match == null) continue;
    if (section == 'lib') {
      libName = match.group(1);
    } else if (section == 'package') {
      pkgName = match.group(1);
    }
  }
  return (libName ?? pkgName)?.replaceAll('-', '_');
}

String? _readPubspecName(File pubspec) {
  if (!pubspec.existsSync()) return null;
  for (final raw in pubspec.readAsLinesSync()) {
    final match = RegExp(r'^name\s*:\s*(\S+)').firstMatch(raw.trim());
    if (match != null) return match.group(1);
  }
  return null;
}

void _updateManifest(
  NativePackageSpec spec,
  String platform,
  String fileName,
  String binarySha,
) {
  final manifestFile = File('${spec.packageDir}/lib/src/native/manifest.json');
  Map<String, Object?> manifest;
  if (manifestFile.existsSync()) {
    try {
      final decoded = jsonDecode(manifestFile.readAsStringSync());
      manifest = decoded is Map<String, Object?>
          ? decoded
          : <String, Object?>{};
    } on FormatException {
      manifest = <String, Object?>{};
    }
  } else {
    manifest = <String, Object?>{};
  }
  final files = manifest['files'] is Map<String, Object?>
      ? Map<String, Object?>.from(manifest['files']! as Map<String, Object?>)
      : <String, Object?>{};
  files['$platform/$fileName'] = <String, Object?>{
    'sha256': binarySha,
  };
  final sortedFiles = Map<String, Object?>.fromEntries(
    files.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
  );
  manifest = <String, Object?>{
    'package': spec.packageName,
    'abi': spec.abi,
    'library': spec.outputLibName,
    'files': sortedFiles,
  };
  manifestFile.parent.createSync(recursive: true);
  manifestFile.writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert(manifest)}\n',
    flush: true,
  );
}

String _computeSourceFingerprint(
  Directory nativeDir, {
  required String targetTriple,
  required String rustcVersion,
  required String rustFlags,
}) {
  final entries = <File>[];
  for (final name in const [
    'Cargo.toml',
    'Cargo.lock',
    'build.rs',
    'rust-toolchain.toml',
    'rust-toolchain',
  ]) {
    final f = File('${nativeDir.path}/$name');
    if (f.existsSync()) entries.add(f);
  }
  final srcDir = Directory('${nativeDir.path}/src');
  if (srcDir.existsSync()) {
    final rsFiles = srcDir
        .listSync(recursive: true, followLinks: false)
        .whereType<File>()
        .where((f) => f.path.endsWith('.rs'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    entries.addAll(rsFiles);
  }

  final buf = BytesBuilder(copy: false);
  buf.add(utf8.encode('target=$targetTriple\n'));
  buf.add(utf8.encode('profile=release\n'));
  buf.add(utf8.encode('rustc=$rustcVersion\n'));
  buf.add(utf8.encode('rustflags=$rustFlags\n'));
  for (final file in entries) {
    final rel = file.path.substring(nativeDir.path.length + 1).replaceAll('\\', '/');
    buf.add(utf8.encode('file=$rel\n'));
    buf.add(file.readAsBytesSync());
    buf.add(const <int>[0]);
  }
  return _sha256Hex(buf.takeBytes());
}

String _libFileName(String logicalName, String platform) {
  if (platform.startsWith('macos-')) return 'lib$logicalName.dylib';
  if (platform.startsWith('windows-')) return '$logicalName.dll';
  return 'lib$logicalName.so';
}

String _detectPlatform() {
  final os = Platform.operatingSystem;
  final ver = Platform.version.toLowerCase();
  var arch = 'unknown';
  if (ver.contains('arm64') || ver.contains('aarch64')) {
    arch = 'arm64';
  } else if (ver.contains('x64') ||
      ver.contains('x86_64') ||
      ver.contains('amd64')) {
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
  if (os == 'linux' &&
      arch != 'unknown' &&
      (File('/lib/ld-musl-x86_64.so.1').existsSync() ||
          File('/lib/ld-musl-aarch64.so.1').existsSync())) {
    return 'linux-$arch-musl';
  }
  return '$os-$arch';
}

String? _runCapture(String exe, List<String> args) {
  try {
    final res = Process.runSync(exe, args);
    if (res.exitCode != 0) return null;
    return res.stdout.toString().trim();
  } on Object {
    return null;
  }
}

Never _fail(String message) {
  stderr.writeln('Error: $message');
  exit(1);
}

const List<int> _k = <int>[
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5,
  0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
  0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc,
  0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7,
  0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
  0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3,
  0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5,
  0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
  0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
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

  var h0 = 0x6a09e667, h1 = 0xbb67ae85, h2 = 0x3c6ef372, h3 = 0xa54ff53a;
  var h4 = 0x510e527f, h5 = 0x9b05688c, h6 = 0x1f83d9ab, h7 = 0x5be0cd19;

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
      h = g; g = f; f = e;
      e = (d + temp1) & 0xFFFFFFFF;
      d = c; c = b; b = a;
      a = (temp1 + temp2) & 0xFFFFFFFF;
    }

    h0 = (h0 + a) & 0xFFFFFFFF; h1 = (h1 + b) & 0xFFFFFFFF;
    h2 = (h2 + c) & 0xFFFFFFFF; h3 = (h3 + d) & 0xFFFFFFFF;
    h4 = (h4 + e) & 0xFFFFFFFF; h5 = (h5 + f) & 0xFFFFFFFF;
    h6 = (h6 + g) & 0xFFFFFFFF; h7 = (h7 + h) & 0xFFFFFFFF;
  }

  final out = StringBuffer();
  for (final word in <int>[h0, h1, h2, h3, h4, h5, h6, h7]) {
    out.write(word.toRadixString(16).padLeft(8, '0'));
  }
  return out.toString();
}
