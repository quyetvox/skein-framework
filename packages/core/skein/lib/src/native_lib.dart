import 'dart:io';
import 'dart:isolate';

/// Resolves prebuilt native (for example Rust `cdylib`) plugin libraries
/// without rebuilding native code in the consuming project.
///
/// Lookup order:
/// 1. [explicitPath] (if provided)
/// 2. [envOverrideKey] environment variable (if provided)
/// 3. `<nativeDir>/<platform>/<fileName>` and `<nativeDir>/<fileName>`
///    (where `nativeDir` defaults to `SKEIN_NATIVE_DIR` or `'native'`)
/// 4. `<executableDir>/native/<platform>/<fileName>` and `<executableDir>/<fileName>`
/// 5. `./native/<platform>/<fileName>` and `./native/<fileName>`
/// 6. Package-bundled prebuilt `package:<packageName>/src/native/<platform>/<fileName>`
///    via `Isolate.resolvePackageUriSync` (enables zero-setup `dart pub get` in JIT)
/// 7. [devFallbacks] (optional monorepo/local build paths)
///
/// On Linux, when `musl` libc is detected (e.g. Alpine containers),
/// `linux-<arch>-musl/` is checked before `linux-<arch>/`.
final class NativeLibraryResolver {
  const NativeLibraryResolver._();

  /// Environment variable naming the centralized directory holding prebuilt
  /// native libraries for all plugins in a host project.
  static const String nativeDirEnvKey = 'SKEIN_NATIVE_DIR';

  /// Normalized platform identifier used as a subdirectory under `native/`,
  /// such as `macos-arm64`, `linux-x64`, `linux-arm64`, `linux-x64-musl`,
  /// or `windows-x64`.
  static String get currentPlatform => platformFor(
        environment: Platform.environment,
        detectMusl: _isMuslLinux(),
      );

  /// Computes the normalized platform identifier for the current OS and
  /// architecture, preferring `linux-<arch>-musl` when [detectMusl] is true.
  static String platformFor({
    String? os,
    String? version,
    Map<String, String>? environment,
    bool detectMusl = false,
  }) {
    final effectiveOs = os ?? Platform.operatingSystem;
    final arch = _normalizedArch(version: version, environment: environment);
    if (effectiveOs == 'linux' && detectMusl && arch != 'unknown') {
      return 'linux-$arch-musl';
    }
    return '$effectiveOs-$arch';
  }

  /// Ordered list of platform subdirectories to check (e.g. on Alpine Linux:
  /// `['linux-x64-musl', 'linux-x64']`; elsewhere: `[currentPlatform]`).
  static List<String> platformCandidates({
    String? os,
    String? version,
    Map<String, String>? environment,
    bool? isMusl,
  }) {
    final effectiveOs = os ?? Platform.operatingSystem;
    final arch = _normalizedArch(version: version, environment: environment);
    final musl = isMusl ?? (effectiveOs == 'linux' && _isMuslLinux());
    if (effectiveOs == 'linux' && musl && arch != 'unknown') {
      return <String>['linux-$arch-musl', 'linux-$arch'];
    }
    return <String>['$effectiveOs-$arch'];
  }

  /// Returns the OS-specific dynamic library file name for a logical
  /// [libraryName] (for example `'skein_image'` -> `'libskein_image.dylib'`
  /// on macOS, `'libskein_image.so'` on Linux, `'skein_image.dll'` on Windows).
  static String fileNameFor(String libraryName) {
    if (Platform.isMacOS) {
      return 'lib$libraryName.dylib';
    }
    if (Platform.isWindows) {
      return '$libraryName.dll';
    }
    return 'lib$libraryName.so';
  }

  /// Attempts to locate the dynamic library for [libraryName], returning its
  /// absolute path or `null` if not found.
  static String? tryResolve(
    String libraryName, {
    String? explicitPath,
    String? nativeDir,
    String? envOverrideKey,
    String? packageName,
    List<String> devFallbacks = const [],
    Map<String, String>? environment,
  }) {
    final env = environment ?? Platform.environment;

    if (explicitPath != null && explicitPath.isNotEmpty) {
      return File(explicitPath).existsSync()
          ? File(explicitPath).absolute.path
          : null;
    }

    if (envOverrideKey != null && envOverrideKey.isNotEmpty) {
      final envPath = env[envOverrideKey]?.trim();
      if (envPath != null && envPath.isNotEmpty && File(envPath).existsSync()) {
        return File(envPath).absolute.path;
      }
    }

    final fileName = fileNameFor(libraryName);
    final platforms = platformCandidates(environment: env);
    final candidates = <String>[];

    final effectiveDir = (nativeDir?.trim().isNotEmpty ?? false)
        ? nativeDir!.trim()
        : env[nativeDirEnvKey]?.trim();

    if (effectiveDir != null && effectiveDir.isNotEmpty) {
      for (final platform in platforms) {
        candidates.add('$effectiveDir/$platform/$fileName');
      }
      candidates.add('$effectiveDir/$fileName');
    }

    final exeDir = _executableDir();
    if (exeDir != null) {
      for (final platform in platforms) {
        candidates.add('$exeDir/native/$platform/$fileName');
      }
      candidates.add('$exeDir/$fileName');
    }

    for (final platform in platforms) {
      candidates.add('native/$platform/$fileName');
    }
    candidates.add('native/$fileName');

    if (packageName != null && packageName.isNotEmpty) {
      for (final platform in platforms) {
        final resolvedPkg = _resolvePackageNativePath(
          packageName,
          '$platform/$fileName',
        );
        if (resolvedPkg != null) {
          candidates.add(resolvedPkg);
        }
      }
    }

    candidates.addAll(devFallbacks);

    for (final candidate in candidates) {
      final file = File(candidate);
      if (file.existsSync()) {
        return file.absolute.path;
      }
    }
    return null;
  }

  /// Resolves the dynamic library for [libraryName] or throws [StateError].
  static String resolve(
    String libraryName, {
    String? explicitPath,
    String? nativeDir,
    String? envOverrideKey,
    String? packageName,
    List<String> devFallbacks = const [],
    Map<String, String>? environment,
  }) {
    final resolved = tryResolve(
      libraryName,
      explicitPath: explicitPath,
      nativeDir: nativeDir,
      envOverrideKey: envOverrideKey,
      packageName: packageName,
      devFallbacks: devFallbacks,
      environment: environment,
    );
    if (resolved != null) {
      return resolved;
    }
    if (explicitPath != null && explicitPath.isNotEmpty) {
      throw StateError(
        'Configured native library "$libraryName" not found at "$explicitPath".',
      );
    }
    final fileName = fileNameFor(libraryName);
    final envHint = envOverrideKey != null ? ' or $envOverrideKey' : '';
    throw StateError(
      'Could not locate $fileName. Place the prebuilt library under '
      'native/$currentPlatform/$fileName, or set $nativeDirEnvKey$envHint.',
    );
  }

  static String? _executableDir() {
    try {
      final exe = Platform.resolvedExecutable;
      if (exe.isEmpty) return null;
      return File(exe).parent.path;
    } on Object {
      return null;
    }
  }

  static String? _resolvePackageNativePath(
    String packageName,
    String relativePath,
  ) {
    try {
      final uri = Uri.parse('package:$packageName/src/native/$relativePath');
      final resolved = Isolate.resolvePackageUriSync(uri);
      if (resolved == null || resolved.scheme != 'file') {
        return null;
      }
      return resolved.toFilePath();
    } on Object {
      return null;
    }
  }

  static bool _isMuslLinux() {
    if (!Platform.isLinux) return false;
    return File('/lib/ld-musl-x86_64.so.1').existsSync() ||
        File('/lib/ld-musl-aarch64.so.1').existsSync();
  }

  static String _normalizedArch({
    String? version,
    Map<String, String>? environment,
  }) {
    final ver = (version ?? Platform.version).toLowerCase();
    if (ver.contains('arm64') || ver.contains('aarch64')) {
      return 'arm64';
    }
    if (ver.contains('x64') ||
        ver.contains('x86_64') ||
        ver.contains('amd64')) {
      return 'x64';
    }

    final env = environment ?? Platform.environment;
    final procArch = env['PROCESSOR_ARCHITECTURE']?.toLowerCase() ?? '';
    if (procArch.contains('arm64') || procArch.contains('aarch64')) {
      return 'arm64';
    }
    if (procArch.contains('amd64') ||
        procArch.contains('x64') ||
        procArch.contains('x86_64')) {
      return 'x64';
    }
    return 'unknown';
  }
}
