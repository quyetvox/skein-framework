import 'dart:io';

final _semverPattern = RegExp(
  r'^(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$',
);
final _nameLinePattern = RegExp(r'^name:\s*(\S+)\s*$', multiLine: true);
final _versionLinePattern = RegExp(r'^version:\s*(\S+)\s*$', multiLine: true);
final _publishToLinePattern =
    RegExp(r'^publish_to:\s*(\S+)\s*$', multiLine: true);

class _PackageInfo {
  const _PackageInfo({
    required this.name,
    required this.version,
    required this.publishTo,
    required this.pubspecFile,
  });

  final String name;
  final String version;
  final String publishTo;
  final File pubspecFile;

  Directory get directory => pubspecFile.parent;
  File get changelogFile => File('${directory.path}/CHANGELOG.md');
}

void main(List<String> args) {
  if (args.isEmpty || args.contains('--help') || args.contains('-h')) {
    _printUsage();
    return;
  }

  final packages = _discoverPackages();
  if (args.contains('--list')) {
    _printPackageList(packages);
    return;
  }

  final dryRun = args.contains('--dry-run');
  final createTag = args.contains('--tag');
  final updateChangelog = !args.contains('--no-changelog');

  final positional = args.where((a) => !a.startsWith('-')).toList();
  final unknownFlags = args
      .where(
        (a) =>
            a.startsWith('-') &&
            a != '--dry-run' &&
            a != '--tag' &&
            a != '--no-changelog',
      )
      .toList();

  if (unknownFlags.isNotEmpty) {
    stderr.writeln('Unknown option(s): ${unknownFlags.join(', ')}');
    _printUsage();
    exit(64);
  }

  if (positional.length != 2) {
    stderr.writeln('Expected <package> <patch|minor|major|X.Y.Z>.');
    _printUsage();
    exit(64);
  }

  final pkgName = positional[0];
  final target = positional[1];
  final pkg = packages[pkgName];

  if (pkg == null) {
    stderr.writeln('Unknown package: $pkgName');
    stderr.writeln('Run with --list to see available packages.');
    exit(64);
  }

  final newVersion = _nextVersion(pkg.version, target);
  if (newVersion == null) {
    stderr.writeln(
      'Invalid version target "$target" for current version "${pkg.version}".',
    );
    exit(64);
  }

  if (newVersion == pkg.version) {
    stderr.writeln('$pkgName is already at version $newVersion.');
    exit(1);
  }

  final tagName = '$pkgName-v$newVersion';
  if (createTag && _gitTagExists(tagName)) {
    stderr.writeln('Git tag already exists: $tagName');
    exit(1);
  }

  final pubspecContent = pkg.pubspecFile.readAsStringSync();
  final updatedPubspec = pubspecContent.replaceFirstMapped(
    _versionLinePattern,
    (_) => 'version: $newVersion',
  );
  if (updatedPubspec == pubspecContent) {
    stderr.writeln('Could not find top-level version line in ${pkg.pubspecFile.path}');
    exit(1);
  }

  stdout.writeln(
    '${dryRun ? '[dry-run] ' : ''}$pkgName: ${pkg.version} -> $newVersion',
  );
  stdout.writeln('  pubspec: ${pkg.pubspecFile.path}');
  if (updateChangelog) {
    stdout.writeln(
      '  changelog: ${pkg.changelogFile.path}'
      '${pkg.changelogFile.existsSync() ? '' : ' (create)'}',
    );
  }
  if (createTag) {
    stdout.writeln('  tag: $tagName');
  }

  if (dryRun) return;

  pkg.pubspecFile.writeAsStringSync(updatedPubspec);

  if (updateChangelog) {
    _prependChangelogEntry(pkg.changelogFile, newVersion);
  }

  if (createTag) {
    final res = Process.runSync(
      'git',
      ['tag', '-a', tagName, '-m', '$pkgName v$newVersion'],
    );
    if (res.exitCode != 0) {
      stderr.writeln('Failed to create git tag $tagName:\n${res.stderr}');
      exit(res.exitCode);
    }
    stdout.writeln('[ok] Created git tag $tagName');
  }

  stdout.writeln('');
  stdout.writeln('Next steps:');
  if (updateChangelog) {
    stdout.writeln('  1. Edit release notes in ${pkg.changelogFile.path}');
  }
  stdout.writeln('  2. Commit changes: git add ${pkg.directory.path} && git commit -m "chore($pkgName): release v$newVersion"');
  if (createTag) {
    stdout.writeln('  3. Push commit & tag: git push && git push origin $tagName');
  } else {
    stdout.writeln('  3. Tag when ready: git tag -a $tagName -m "$pkgName v$newVersion" && git push origin $tagName');
  }
}

void _printUsage() {
  stdout.writeln('''
Independent per-package release helper for Skein monorepo.

Usage:
  dart run tool/release.dart --list
  dart run tool/release.dart <package> <patch|minor|major|X.Y.Z> [options]

Options:
  --list          List all packages, versions, and publish targets.
  --dry-run       Show changes without modifying files or creating tags.
  --tag           Create annotated git tag <package>-v<version>.
  --no-changelog  Do not update or create CHANGELOG.md.
  -h, --help      Show this help message.

Notes:
  - When bumping from a prerelease (e.g. 0.0.1-dev.1):
      patch -> 0.0.1, minor -> 0.1.0, major -> 1.0.0.
  - Does not auto-commit or auto-push.
''');
}

Map<String, _PackageInfo> _discoverPackages() {
  final root = Directory('packages');
  if (!root.existsSync()) {
    stderr.writeln('Run this script from the repository root (missing packages/).');
    exit(64);
  }

  final found = <String, _PackageInfo>{};
  for (final group in root.listSync().whereType<Directory>()) {
    for (final pkgDir in group.listSync().whereType<Directory>()) {
      final pubspec = File('${pkgDir.path}/pubspec.yaml');
      if (!pubspec.existsSync()) continue;
      final content = pubspec.readAsStringSync();
      final nameMatch = _nameLinePattern.firstMatch(content);
      final versionMatch = _versionLinePattern.firstMatch(content);
      if (nameMatch == null || versionMatch == null) continue;
      final publishMatch = _publishToLinePattern.firstMatch(content);
      final name = nameMatch.group(1)!;
      found[name] = _PackageInfo(
        name: name,
        version: versionMatch.group(1)!,
        publishTo: publishMatch?.group(1) ?? 'pub.dev',
        pubspecFile: pubspec,
      );
    }
  }

  final sortedKeys = found.keys.toList()..sort();
  return {for (final key in sortedKeys) key: found[key]!};
}

void _printPackageList(Map<String, _PackageInfo> packages) {
  for (final pkg in packages.values) {
    final name = pkg.name.padRight(20);
    final version = pkg.version.padRight(14);
    final pub = pkg.publishTo.padRight(8);
    stdout.writeln('$name $version $pub ${pkg.directory.path}');
  }
  stdout.writeln('\nTotal: ${packages.length} packages.');
}

String? _nextVersion(String current, String target) {
  if (_semverPattern.hasMatch(target)) {
    return target;
  }

  final match = _semverPattern.firstMatch(current);
  if (match == null) return null;

  final major = int.parse(match.group(1)!);
  final minor = int.parse(match.group(2)!);
  final patch = int.parse(match.group(3)!);
  final isPrerelease = match.group(4) != null;

  switch (target) {
    case 'patch':
      return isPrerelease
          ? '$major.$minor.$patch'
          : '$major.$minor.${patch + 1}';
    case 'minor':
      return isPrerelease && patch == 0 && minor > 0
          ? '$major.$minor.0'
          : '$major.${minor + 1}.0';
    case 'major':
      return isPrerelease && minor == 0 && patch == 0 && major > 0
          ? '$major.0.0'
          : '${major + 1}.0.0';
    default:
      return null;
  }
}

void _prependChangelogEntry(File changelog, String version) {
  final header = '## $version\n\n- TBD\n';
  if (!changelog.existsSync()) {
    changelog.writeAsStringSync(header);
    return;
  }
  final existing = changelog.readAsStringSync();
  if (existing.startsWith('## $version\n') || existing.startsWith('## $version ')) {
    return;
  }
  changelog.writeAsStringSync('$header\n$existing');
}

bool _gitTagExists(String tagName) {
  final res = Process.runSync(
    'git',
    ['rev-parse', '-q', '--verify', 'refs/tags/$tagName'],
  );
  return res.exitCode == 0;
}
