import 'dart:io';

/// Zero-reflection, AOT-safe file-based route generator inspired by Dart Frog.
///
/// Scans `routes/` and generates `lib/generated/routes.g.dart`:
/// - `index.dart` maps to the parent directory path
/// - `[param].dart` maps to `:param`
/// - `_middleware.dart` wraps routes in its directory and subdirectories
/// - Exported HTTP method functions (`get`, `post`, `put`, `patch`, `delete`)
///   are wired directly onto `app.router`
void main() {
  final routesDir = Directory('routes');
  if (!routesDir.existsSync()) {
    stderr.writeln('Error: routes/ directory not found.');
    exit(1);
  }

  final routeFiles = <File>[];
  final middlewareByDir = <String, File>{};

  for (final entity in routesDir.listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.dart')) {
      continue;
    }
    final rel = _normalize(entity.path);
    final name = rel.split('/').last;
    if (name == '_middleware.dart') {
      final dir = _parentDir(rel);
      middlewareByDir[dir] = entity;
    } else if (!name.startsWith('_')) {
      routeFiles.add(entity);
    }
  }
  routeFiles.sort((a, b) => a.path.compareTo(b.path));

  final imports = <String>[
    "import 'package:skein/skein.dart';",
  ];
  final mwAliases = <String, String>{};
  var mwIdx = 0;
  final sortedMwDirs = middlewareByDir.keys.toList()..sort();
  for (final dir in sortedMwDirs) {
    final alias = 'mw_${mwIdx++}';
    final rel = _normalize(middlewareByDir[dir]!.path);
    mwAliases[dir] = alias;
    imports.add("import '../../$rel' as $alias;");
  }

  final registrations = <String>[];
  final table = <String>[];
  final seenRoutes = <String>{};
  var routeIdx = 0;

  for (final file in routeFiles) {
    final rel = _normalize(file.path);
    final alias = 'r_${routeIdx++}';
    final routePath = _fileToRoutePath(rel);
    final methods = _detectMethods(file.readAsStringSync());
    if (methods.isEmpty) {
      continue;
    }
    imports.add("import '../../$rel' as $alias;");

    final chain = _middlewareChainFor(rel, sortedMwDirs, mwAliases);
    for (final method in methods) {
      final key = '${method.toUpperCase()} $routePath';
      if (!seenRoutes.add(key)) {
        stderr.writeln('Error: Duplicate route detected: $key ($rel)');
        exit(1);
      }
      var handlerExpr = '$alias.$method';
      for (final mw in chain.reversed) {
        handlerExpr = '$mw.middleware($handlerExpr)';
      }
      registrations.add("  app.router.$method('$routePath', $handlerExpr);");
      table.add(
        '  ${method.toUpperCase().padRight(6)} ${routePath.padRight(20)} '
        '<- $rel'
        '${chain.isEmpty ? '' : '  [mw: ${chain.length}]'}',
      );
    }
  }

  final outFile = File('bin/routes.g.dart');
  outFile.parent.createSync(recursive: true);
  final buf = StringBuffer()
    ..writeln('// GENERATED CODE - DO NOT MODIFY BY HAND.')
    ..writeln('// Run: dart run tool/generate_routes.dart')
    ..writeln();
  for (final line in imports) {
    buf.writeln(line.replaceAll('../../', '../'));
  }
  buf
    ..writeln()
    ..writeln('/// Registers all routes discovered under `routes/` onto [app].')
    ..writeln('void registerGeneratedRoutes(SkeinApp app) {');
  for (final line in registrations) {
    buf.writeln(line);
  }
  buf.writeln('}');
  outFile.writeAsStringSync(buf.toString());

  stdout.writeln('Generated ${outFile.path} (${registrations.length} routes):');
  for (final row in table) {
    stdout.writeln(row);
  }
}

String _normalize(String path) => path.replaceAll('\\', '/');

String _parentDir(String rel) {
  final idx = rel.lastIndexOf('/');
  return idx == -1 ? '' : rel.substring(0, idx);
}

String _fileToRoutePath(String rel) {
  var path = rel;
  if (path.startsWith('routes/')) {
    path = path.substring('routes/'.length);
  }
  if (path.endsWith('.dart')) {
    path = path.substring(0, path.length - '.dart'.length);
  }
  final segments = path.split('/').where((s) => s.isNotEmpty).toList();
  if (segments.isNotEmpty && segments.last == 'index') {
    segments.removeLast();
  }
  final mapped = segments.map((s) {
    if (s.startsWith('[') && s.endsWith(']')) {
      return ':${s.substring(1, s.length - 1)}';
    }
    return s;
  });
  return '/${mapped.join('/')}';
}

List<String> _detectMethods(String source) {
  final found = <String>[];
  for (final method in const ['get', 'post', 'put', 'patch', 'delete']) {
    final pattern = RegExp(
      r'Future<SkeinResponse>\s+' + method + r'\s*\(',
    );
    if (pattern.hasMatch(source)) {
      found.add(method);
    }
  }
  return found;
}

List<String> _middlewareChainFor(
  String rel,
  List<String> sortedMwDirs,
  Map<String, String> mwAliases,
) {
  final chain = <String>[];
  for (final dir in sortedMwDirs) {
    if (rel == dir || rel.startsWith('$dir/')) {
      chain.add(mwAliases[dir]!);
    }
  }
  return chain;
}
