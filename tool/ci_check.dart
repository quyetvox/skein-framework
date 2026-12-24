import 'dart:io';

/// Lightweight pre-push guard matching repository CI rules.
///
/// Usage:
///   dart run tool/ci_check.dart          # fast config/repo checks
///   dart run tool/ci_check.dart --full   # also run fmt, clippy, dart analyze
Future<void> main(List<String> args) async {
  final full = args.contains('--full');
  final errors = <String>[];

  _checkGitignore(errors);
  _checkCiMatrixPaths(errors);
  _checkReleaseNativeWorkflow(errors);

  if (errors.isNotEmpty) {
    stderr.writeln('CI config check failed:');
    for (final err in errors) {
      stderr.writeln('  - $err');
    }
    exit(1);
  }
  stdout.writeln('[ok] CI config checks passed.');

  if (!full) return;

  const nativePackages = <String>[
    'packages/core/skein',
    'packages/hybrid/skein_image',
    'packages/hybrid/skein_doc',
  ];

  for (final pkg in nativePackages) {
    stdout.writeln('=== Checking $pkg ===');
    await _run('cargo',
        ['fmt', '--check', '--manifest-path', '$pkg/native/Cargo.toml']);
    await _run('cargo', [
      'clippy',
      '--manifest-path',
      '$pkg/native/Cargo.toml',
      '--all-targets',
      '--',
      '-D',
      'warnings',
    ]);
    await _run(
        'dart', ['format', '--output=none', '--set-exit-if-changed', '.'],
        workingDirectory: pkg);
    await _run('dart', ['analyze', '--fatal-infos'], workingDirectory: pkg);
  }

  stdout.writeln('[ok] Full local CI checks passed.');
}

void _checkGitignore(List<String> errors) {
  final file = File('.gitignore');
  if (!file.existsSync()) return;
  for (final line in file.readAsLinesSync()) {
    final trimmed = line.trim();
    if (trimmed == '.github/' || trimmed == '.github') {
      errors
          .add('.gitignore must not ignore .github/ (workflows can go stale).');
      return;
    }
  }
}

void _checkCiMatrixPaths(List<String> errors) {
  final file = File('.github/workflows/ci.yml');
  if (!file.existsSync()) {
    errors.add('Missing .github/workflows/ci.yml.');
    return;
  }
  final lines = file.readAsLinesSync();
  String? currentSection;
  final pathPattern =
      RegExp(r'^\s*-\s+((?:packages|examples)/[A-Za-z0-9_./-]+)\s*$');

  for (final line in lines) {
    final trimmed = line.trim();
    if (trimmed == 'package:' || trimmed == 'example:') {
      currentSection = trimmed;
      continue;
    }
    if (currentSection != null) {
      final match = pathPattern.firstMatch(line);
      if (match != null) {
        final relPath = match.group(1)!;
        if (!Directory(relPath).existsSync()) {
          errors.add(
              'ci.yml $currentSection lists missing directory "$relPath".');
        }
      } else if (trimmed.isNotEmpty && !trimmed.startsWith('#')) {
        currentSection = null;
      }
    }
  }
}

void _checkReleaseNativeWorkflow(List<String> errors) {
  final file = File('.github/workflows/release-native.yml');
  if (!file.existsSync()) {
    errors.add('Missing .github/workflows/release-native.yml.');
    return;
  }
  final content = file.readAsStringSync();
  if (!RegExp(r'^\s*platform:\s*\[', multiLine: true).hasMatch(content)) {
    errors.add(
      'release-native.yml matrix must list `platform: [...]` so include entries cross-product cleanly.',
    );
  }
  final buildStep = RegExp(
    r'- name: Build and stage native library[\s\S]*?(?=\n\s*- name:|\Z)',
  ).firstMatch(content);
  if (buildStep == null || !buildStep.group(0)!.contains('shell: bash')) {
    errors.add(
      'release-native.yml "Build and stage native library" step must set `shell: bash` for windows-latest.',
    );
  }
}

Future<void> _run(
  String exe,
  List<String> args, {
  String? workingDirectory,
}) async {
  final res = await Process.run(
    exe,
    args,
    workingDirectory: workingDirectory,
  );
  if (res.exitCode != 0) {
    stderr.write(res.stdout);
    stderr.write(res.stderr);
    stderr.writeln('Command failed: $exe ${args.join(' ')}');
    exit(res.exitCode);
  }
}
