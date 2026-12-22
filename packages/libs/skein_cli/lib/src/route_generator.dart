import 'dart:io';

import 'route_scanner.dart';

/// Result of running [RouteGenerator.generate].
class GenerateResult {
  /// Creates a [GenerateResult].
  const GenerateResult({
    required this.manifest,
    required this.outputFile,
    required this.content,
    required this.changed,
  });

  /// Scanned route manifest.
  final RouteManifest manifest;

  /// Target generated file (e.g. `bin/routes.g.dart`).
  final File outputFile;

  /// Rendered Dart source code.
  final String content;

  /// Whether the target file was missing or its content differed.
  final bool changed;
}

/// Renders a [RouteManifest] into zero-reflection, AOT-safe Dart code.
class RouteGenerator {
  /// Creates a [RouteGenerator].
  const RouteGenerator({this.scanner = const RouteScanner()});

  /// Scanner used to inspect `routes/`.
  final RouteScanner scanner;

  /// Default output path relative to the project root.
  static const String defaultOutputPath = 'bin/routes.g.dart';

  /// Scans [projectDir] and renders the generated routes file content.
  String render(
    RouteManifest manifest, {
    String outputRelativePath = defaultOutputPath,
  }) {
    final normalizedOut = outputRelativePath.replaceAll('\\', '/');
    final outDir = _parentDir(normalizedOut);

    final buf = StringBuffer()
      ..writeln('// GENERATED CODE - DO NOT MODIFY BY HAND.')
      ..writeln('// Run: skein generate')
      ..writeln()
      ..writeln("import 'package:skein/skein.dart';");

    for (final mw in manifest.middlewares) {
      final importPath = _computeRelativeImport(outDir, mw.relativePath);
      buf.writeln("import '$importPath' as ${mw.alias};");
    }
    for (final route in manifest.routeFiles) {
      final importPath = _computeRelativeImport(outDir, route.relativePath);
      buf.writeln("import '$importPath' as ${route.alias};");
    }

    buf
      ..writeln()
      ..writeln(
          '/// Registers all routes discovered under `routes/` onto [app].')
      ..writeln('void registerGeneratedRoutes(SkeinApp app) {');
    for (final reg in manifest.registrations) {
      String handlerExpr;
      if (reg.boundParams.isEmpty) {
        handlerExpr = '${reg.alias}.${reg.method}';
      } else {
        final args = reg.boundParams
            .map((name) => "$name: req.params['$name']!")
            .join(', ');
        handlerExpr = '(req) => ${reg.alias}.${reg.method}(req, $args)';
      }
      for (final mw in reg.middlewareAliases.reversed) {
        handlerExpr = '$mw.middleware($handlerExpr)';
      }
      buf.writeln(
        "  app.router.${reg.method}('${reg.routePath}', $handlerExpr);",
      );
    }
    buf.writeln('}');
    return buf.toString();
  }

  /// Scans [projectDir], renders `routes.g.dart`, and writes it unless
  /// [checkOnly] is `true`.
  GenerateResult generate(
    Directory projectDir, {
    String outputRelativePath = defaultOutputPath,
    bool checkOnly = false,
  }) {
    final manifest = scanner.scan(projectDir);
    final content = render(manifest, outputRelativePath: outputRelativePath);
    final outputFile = File('${projectDir.path}/$outputRelativePath');

    final existing =
        outputFile.existsSync() ? outputFile.readAsStringSync() : null;
    final changed = existing != content;

    if (!checkOnly && changed) {
      outputFile.parent.createSync(recursive: true);
      outputFile.writeAsStringSync(content);
    }

    return GenerateResult(
      manifest: manifest,
      outputFile: outputFile,
      content: content,
      changed: changed,
    );
  }
}

String _parentDir(String rel) {
  final idx = rel.lastIndexOf('/');
  return idx == -1 ? '' : rel.substring(0, idx);
}

String _computeRelativeImport(String fromDir, String toFile) {
  final fromParts =
      fromDir.split('/').where((s) => s.isNotEmpty).toList(growable: false);
  final toParts =
      toFile.split('/').where((s) => s.isNotEmpty).toList(growable: false);

  var common = 0;
  while (common < fromParts.length &&
      common < toParts.length &&
      fromParts[common] == toParts[common]) {
    common++;
  }

  final ups = List.filled(fromParts.length - common, '..');
  final rest = toParts.sublist(common);
  return [...ups, ...rest].join('/');
}
