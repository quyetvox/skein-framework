import 'dart:io';

import 'route_generator.dart';
import 'route_scanner.dart';

/// Exception thrown when scaffolding a project, route, or middleware fails.
class ScaffoldException implements Exception {
  /// Creates a [ScaffoldException] with a user-facing [message].
  const ScaffoldException(this.message);

  /// Human-readable error message.
  final String message;

  @override
  String toString() => message;
}

/// Scaffolds Skein projects, routes, and middleware files.
class SkeinScaffolder {
  /// Creates a [SkeinScaffolder].
  const SkeinScaffolder({this.generator = const RouteGenerator()});

  /// Generator used to emit `bin/routes.g.dart` after creating a project.
  final RouteGenerator generator;

  static final RegExp _packageNamePattern = RegExp(r'^[a-z][a-z0-9_]*$');
  static final RegExp _segmentPattern =
      RegExp(r'^(\[[a-zA-Z_][a-zA-Z0-9_]*\]|[a-zA-Z0-9_-]+)$');

  /// Validates that [name] is a legal Dart package identifier.
  static void validateProjectName(String name) {
    if (!_packageNamePattern.hasMatch(name)) {
      throw ScaffoldException(
        'Invalid project name "$name". '
        'Use lowercase letters, digits, and underscores starting with a letter.',
      );
    }
  }

  /// Normalizes and validates a user-supplied route or middleware path
  /// relative to `routes/`.
  static String normalizeRouteSubpath(String rawPath) {
    var path = rawPath.trim().replaceAll('\\', '/');
    while (path.startsWith('/')) {
      path = path.substring(1);
    }
    while (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    if (path == 'routes') {
      return '';
    }
    if (path.startsWith('routes/')) {
      path = path.substring('routes/'.length);
    }
    if (path.endsWith('.dart')) {
      path = path.substring(0, path.length - '.dart'.length);
    }
    if (path.isEmpty) {
      return '';
    }
    final segments = path.split('/');
    for (final segment in segments) {
      if (segment.isEmpty || segment == '.' || segment == '..') {
        throw ScaffoldException(
          'Invalid path "$rawPath": must not contain empty or traversal segments.',
        );
      }
      if (!_segmentPattern.hasMatch(segment)) {
        throw ScaffoldException(
          'Invalid path segment "$segment" in "$rawPath".',
        );
      }
    }
    return segments.join('/');
  }

  /// Creates a new Skein project at `<parentDir>/<projectName>`.
  ///
  /// When [skeinPath] is provided, `pubspec.yaml` uses a local `path:`
  /// dependency to that directory (handy in monorepos and local testing).
  Directory createProject({
    required String projectName,
    required Directory parentDir,
    String? skeinPath,
    String? skeinTestingPath,
  }) {
    validateProjectName(projectName);

    final targetDir = Directory('${parentDir.path}/$projectName');
    if (targetDir.existsSync()) {
      throw ScaffoldException(
        'Target directory already exists: ${targetDir.path}',
      );
    }

    targetDir.createSync(recursive: true);

    final skeinDep = skeinPath != null
        ? '  skein:\n    path: $skeinPath'
        : '  skein: ^0.0.1-dev.1';
    final testingDep = skeinTestingPath != null
        ? '  skein_testing:\n    path: $skeinTestingPath'
        : '';

    _writeFile(targetDir, 'pubspec.yaml', '''
name: $projectName
description: A Skein backend service.
version: 0.1.0
publish_to: none

environment:
  sdk: ^3.5.0

dependencies:
$skeinDep

dev_dependencies:
  lints: ^4.0.0
${testingDep.isEmpty ? '' : '$testingDep\n'}  test: ^1.25.0
''');

    _writeFile(targetDir, 'analysis_options.yaml', '''
include: package:lints/recommended.yaml

linter:
  rules:
    file_names: false
    prefer_final_locals: true
    prefer_single_quotes: true
''');

    _writeFile(targetDir, '.gitignore', '''
.dart_tool/
build/
pubspec.lock
''');

    _writeFile(targetDir, 'routes/_middleware.dart', '''
import 'package:skein/skein.dart';

/// Root middleware applied to every route under `routes/`.
Handler middleware(Handler next) {
  return (SkeinRequest req) async {
    final res = await next(req);
    return SkeinResponse(
      statusCode: res.statusCode,
      headers: {
        ...res.headers,
        'x-request-id': req.requestId,
      },
      bodyBytes: res.bodyBytes,
    );
  };
}
''');

    _writeFile(targetDir, 'routes/index.dart', '''
import 'package:skein/skein.dart';

/// `GET /` — service information.
Future<SkeinResponse> get(SkeinRequest req) async {
  return SkeinResponse.json(const {
    'service': '$projectName',
    'status': 'ok',
  });
}
''');

    _writeFile(targetDir, 'bin/server.dart', '''
import 'dart:io';

import 'package:skein/skein.dart';

import 'routes.g.dart';

Future<void> main() async {
  final port = int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080;

  final app = SkeinApp(
    config: const SkeinConfig(
      maxBodyBytes: 1024 * 1024,
      bodyReadTimeout: Duration(seconds: 15),
      requestTimeout: Duration(seconds: 30),
    ),
  );

  await app.initialize();
  registerGeneratedRoutes(app);

  app.router.get('/healthz', (req) async {
    return SkeinResponse.json(const {'status': 'ok'});
  });
  app.router.get('/readyz', (req) async {
    final report = await app.health.checkReadiness(req.cancellationToken);
    return SkeinResponse.json(
      report.toJson(),
      statusCode: report.healthy ? 200 : 503,
    );
  });

  final server = await app.start(port: port);
  app.listenForShutdownSignals();
  stdout.writeln(
    '$projectName listening on http://127.0.0.1:\${server.port}',
  );
}
''');

    _writeFile(targetDir, 'Dockerfile', defaultDockerfile);

    _writeFile(targetDir, 'README.md', '''
# $projectName

A Skein backend service with file-based routing.

## Development

```bash
dart pub get
skein list
skein dev
```

## Production Build

```bash
skein build --compile
```
''');

    generator.generate(targetDir);
    return targetDir;
  }

  /// Creates a new route file under `<projectDir>/routes/`.
  File createRoute({
    required Directory projectDir,
    required String routeSubpath,
    List<String> methods = const ['get'],
  }) {
    final normalized = normalizeRouteSubpath(routeSubpath);
    final relPath =
        normalized.isEmpty ? 'routes/index.dart' : 'routes/$normalized.dart';
    final file = File('${projectDir.path}/$relPath');
    if (file.existsSync()) {
      throw ScaffoldException('Route file already exists: $relPath');
    }

    final cleanMethods = <String>[];
    for (final method in methods) {
      final lower = method.trim().toLowerCase();
      if (!supportedHttpMethods.contains(lower)) {
        throw ScaffoldException(
          'Unsupported HTTP method "$method". '
          'Supported: ${supportedHttpMethods.join(', ')}.',
        );
      }
      if (!cleanMethods.contains(lower)) {
        cleanMethods.add(lower);
      }
    }
    if (cleanMethods.isEmpty) {
      throw const ScaffoldException('At least one HTTP method is required.');
    }

    final urlPath = filePathToRoutePath(relPath);
    final paramNames = extractRouteParams(urlPath);
    final buf = StringBuffer()
      ..writeln("import 'package:skein/skein.dart';")
      ..writeln();

    for (final method in cleanMethods) {
      buf.writeln('/// `${method.toUpperCase()} $urlPath` handler.');
      if (paramNames.isEmpty) {
        buf
          ..writeln('Future<SkeinResponse> $method(SkeinRequest req) async {')
          ..writeln('  return SkeinResponse.json(const {')
          ..writeln("    'method': '${method.toUpperCase()}',")
          ..writeln("    'path': '$urlPath',")
          ..writeln('  });')
          ..writeln('}')
          ..writeln();
      } else {
        final namedParams =
            paramNames.map((p) => 'required String $p,').join('\n  ');
        buf
          ..writeln('Future<SkeinResponse> $method(')
          ..writeln('  SkeinRequest req, {')
          ..writeln('  $namedParams')
          ..writeln('}) async {')
          ..writeln('  return SkeinResponse.json({')
          ..writeln("    'method': '${method.toUpperCase()}',")
          ..writeln("    'path': '$urlPath',");
        for (final p in paramNames) {
          buf.writeln("    '$p': $p,");
        }
        buf
          ..writeln('  });')
          ..writeln('}')
          ..writeln();
      }
    }

    file.parent.createSync(recursive: true);
    file.writeAsStringSync('${buf.toString().trimRight()}\n');
    return file;
  }

  /// Creates a new `_middleware.dart` file under `<projectDir>/routes/`.
  File createMiddleware({
    required Directory projectDir,
    String routeSubpath = '',
  }) {
    final normalized = normalizeRouteSubpath(routeSubpath);
    final relPath = normalized.isEmpty
        ? 'routes/_middleware.dart'
        : 'routes/$normalized/_middleware.dart';
    final file = File('${projectDir.path}/$relPath');
    if (file.existsSync()) {
      throw ScaffoldException('Middleware file already exists: $relPath');
    }

    final scope = normalized.isEmpty ? 'routes/' : 'routes/$normalized/';
    file.parent.createSync(recursive: true);
    file.writeAsStringSync('''
import 'package:skein/skein.dart';

/// Middleware applied to all routes under `$scope`.
Handler middleware(Handler next) {
  return (SkeinRequest req) async {
    return await next(req);
  };
}
''');
    return file;
  }

  void _writeFile(Directory root, String relativePath, String content) {
    final file = File('${root.path}/$relativePath');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  }
}

/// Default multi-stage AOT `Dockerfile` for Skein services.
const String defaultDockerfile = '''
FROM dart:stable AS build
WORKDIR /app

COPY pubspec.* ./
RUN dart pub get

COPY . .
RUN dart compile exe bin/server.dart -o /app/server

FROM scratch
COPY --from=build /runtime/ /
COPY --from=build /app/server /app/server

ENV PORT=8080
EXPOSE 8080
CMD ["/app/server"]
''';
