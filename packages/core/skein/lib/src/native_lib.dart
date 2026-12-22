import 'dart:io';

/// Resolves prebuilt native (for example Rust `cdylib`) plugin libraries from
/// a single host-managed directory (`native/<platform>/`) without rebuilding
/// native code in the consuming project.
///
/// Lookup order:
/// 1. [explicitPath] (if provided)
/// 2. [envOverrideKey] environment variable (if provided)
/// 3. `<nativeDir>/<platform>/<fileName>` and `<nativeDir>/<fileName>`
///    (where `nativeDir` defaults to `SKEIN_NATIVE_DIR` or `'native'`)
/// 4. `./native/<platform>/<fileName>` and `./native/<fileName>`
/// 5. [devFallbacks] (optional monorepo/local build paths)
final class NativeLibraryResolver {
  const NativeLibraryResolver._();

  /// Environment variable naming the centralized directory holding prebuilt
  /// native libraries for all plugins in a host project.
  static const String nativeDirEnvKey = 'SKEIN_NATIVE_DIR';

  /// Normalized platform identifier used as a subdirectory under `native/`,
  /// such as `macos-arm64`, `linux-x64`, `linux-arm64`, or `windows-x64`.
  ///
  /// If architecture detection cannot match a known ABI, the suffix is
  /// `unknown`. In that case, set `SkeinConfig(nativeDir: ...)` or
  /// `SKEIN_NATIVE_DIR` to point directly at the directory holding the
  /// prebuilt library files.
  static String get currentPlatform {
    final os = Platform.operatingSystem;
    final arch = _normalizedArch();
    return '$os-$arch';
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
    final platform = '${Platform.operatingSystem}-${_normalizedArch(env)}';
    final candidates = <String>[];

    final effectiveDir = (nativeDir?.trim().isNotEmpty ?? false)
        ? nativeDir!.trim()
        : env[nativeDirEnvKey]?.trim();

    if (effectiveDir != null && effectiveDir.isNotEmpty) {
      candidates.add('$effectiveDir/$platform/$fileName');
      candidates.add('$effectiveDir/$fileName');
    }

    candidates.add('native/$platform/$fileName');
    candidates.add('native/$fileName');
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
    List<String> devFallbacks = const [],
    Map<String, String>? environment,
  }) {
    final resolved = tryResolve(
      libraryName,
      explicitPath: explicitPath,
      nativeDir: nativeDir,
      envOverrideKey: envOverrideKey,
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

  static String _normalizedArch([Map<String, String>? environment]) {
    final version = Platform.version.toLowerCase();
    if (version.contains('arm64') || version.contains('aarch64')) {
      return 'arm64';
    }
    if (version.contains('x64') ||
        version.contains('x86_64') ||
        version.contains('amd64')) {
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
