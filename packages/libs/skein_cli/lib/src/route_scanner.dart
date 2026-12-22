import 'dart:io';

/// Supported HTTP method handler function names discovered in route files.
const List<String> supportedHttpMethods = [
  'get',
  'post',
  'put',
  'patch',
  'delete',
  'options',
  'head',
];

/// Exception thrown when scanning or validating `routes/` fails.
class RouteScanException implements Exception {
  /// Creates a [RouteScanException] with a user-facing [message].
  const RouteScanException(this.message);

  /// Human-readable error message.
  final String message;

  @override
  String toString() => message;
}

/// A discovered `_middleware.dart` file scoped to [directory].
class MiddlewareEntry {
  /// Creates a [MiddlewareEntry].
  const MiddlewareEntry({
    required this.directory,
    required this.relativePath,
    required this.alias,
  });

  /// Normalized directory relative to the project root (e.g. `routes/images`).
  final String directory;

  /// Normalized file path relative to the project root.
  final String relativePath;

  /// Generated Dart import alias (e.g. `mw_0`).
  final String alias;
}

/// A discovered route file and its exported HTTP handler methods.
class RouteFileEntry {
  /// Creates a [RouteFileEntry].
  const RouteFileEntry({
    required this.relativePath,
    required this.routePath,
    required this.alias,
    required this.methods,
    required this.middlewareAliases,
    this.paramNames = const [],
    this.methodParams = const {},
  });

  /// Normalized file path relative to the project root.
  final String relativePath;

  /// URL path pattern (e.g. `/users/:id`).
  final String routePath;

  /// Generated Dart import alias (e.g. `r_0`).
  final String alias;

  /// Sorted HTTP method function names exported by this file.
  final List<String> methods;

  /// Middleware import aliases ordered from outermost to innermost.
  final List<String> middlewareAliases;

  /// Dynamic segment names extracted from [routePath] in order.
  final List<String> paramNames;

  /// Declared named path parameters per exported HTTP method.
  final Map<String, List<String>> methodParams;
}

/// A single registered `(method, routePath)` endpoint.
class RouteRegistration {
  /// Creates a [RouteRegistration].
  const RouteRegistration({
    required this.method,
    required this.routePath,
    required this.relativePath,
    required this.alias,
    required this.middlewareAliases,
    this.paramNames = const [],
    this.boundParams = const [],
  });

  /// Lowercase HTTP method name (e.g. `get`).
  final String method;

  /// URL path pattern (e.g. `/users/:id`).
  final String routePath;

  /// Normalized source file path relative to the project root.
  final String relativePath;

  /// Import alias of the route file.
  final String alias;

  /// Middleware import aliases ordered from outermost to innermost.
  final List<String> middlewareAliases;

  /// Dynamic segment names extracted from [routePath] in order.
  final List<String> paramNames;

  /// Named path parameters declared by this handler and bound at codegen time.
  final List<String> boundParams;

  /// Structural key used to detect conflicting routes (e.g. `GET /users/:*`).
  String get conflictKey {
    final segments = _splitRouteSegments(routePath)
        .map((s) => s.startsWith(':') ? ':*' : s)
        .join('/');
    return '${method.toUpperCase()} /$segments';
  }
}

/// Complete, validated snapshot of all routes and middleware under `routes/`.
class RouteManifest {
  /// Creates a [RouteManifest].
  const RouteManifest({
    required this.middlewares,
    required this.routeFiles,
    required this.registrations,
  });

  /// Discovered `_middleware.dart` files sorted by directory.
  final List<MiddlewareEntry> middlewares;

  /// Discovered route files that export at least one handler method.
  final List<RouteFileEntry> routeFiles;

  /// Flattened route registrations ordered deterministically for matching
  /// (static segments before dynamic `:param` segments).
  final List<RouteRegistration> registrations;

  /// Formats a human-readable route table suitable for `skein list`.
  String formatTable() {
    if (registrations.isEmpty) {
      return 'No routes found under routes/.';
    }
    final methodWidth = 7;
    var pathWidth = 10;
    for (final reg in registrations) {
      if (reg.routePath.length > pathWidth) {
        pathWidth = reg.routePath.length;
      }
    }
    final buf = StringBuffer();
    for (final reg in registrations) {
      final mw = reg.middlewareAliases.isEmpty
          ? ''
          : '  [mw: ${reg.middlewareAliases.length}]';
      buf.writeln(
        '  ${reg.method.toUpperCase().padRight(methodWidth)} '
        '${reg.routePath.padRight(pathWidth)} '
        '<- ${reg.relativePath}$mw',
      );
    }
    return buf.toString().trimRight();
  }
}

/// Scans a Skein project's `routes/` directory into a validated
/// [RouteManifest].
class RouteScanner {
  /// Creates a [RouteScanner].
  const RouteScanner();

  /// Scans `<projectDir>/routes` and returns a deterministic [RouteManifest].
  ///
  /// Throws [RouteScanException] if `routes/` is missing or contains
  /// conflicting route registrations.
  RouteManifest scan(Directory projectDir) {
    final routesDir = Directory('${projectDir.path}/routes');
    if (!routesDir.existsSync()) {
      throw RouteScanException(
        'Error: routes/ directory not found in ${projectDir.path}.',
      );
    }

    final rootPath = _normalizePath(projectDir.absolute.path);
    final routeFilesOnDisk = <File>[];
    final middlewareByDir = <String, String>{};

    for (final entity in routesDir.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) {
        continue;
      }
      final rel = _relativeFrom(rootPath, _normalizePath(entity.absolute.path));
      final fileName = rel.split('/').last;
      if (fileName == '_middleware.dart') {
        middlewareByDir[_parentDir(rel)] = rel;
      } else if (!fileName.startsWith('_')) {
        routeFilesOnDisk.add(entity);
      }
    }

    routeFilesOnDisk.sort((a, b) {
      final ra = _relativeFrom(rootPath, _normalizePath(a.absolute.path));
      final rb = _relativeFrom(rootPath, _normalizePath(b.absolute.path));
      return ra.compareTo(rb);
    });

    final sortedMwDirs = middlewareByDir.keys.toList()..sort();
    final middlewares = <MiddlewareEntry>[];
    final mwAliasesByDir = <String, String>{};
    for (var i = 0; i < sortedMwDirs.length; i++) {
      final dir = sortedMwDirs[i];
      final alias = 'mw_$i';
      mwAliasesByDir[dir] = alias;
      middlewares.add(
        MiddlewareEntry(
          directory: dir,
          relativePath: middlewareByDir[dir]!,
          alias: alias,
        ),
      );
    }

    final discovered = <_DiscoveredFile>[];
    for (final file in routeFilesOnDisk) {
      final rel = _relativeFrom(rootPath, _normalizePath(file.absolute.path));
      final routePath = filePathToRoutePath(rel);
      final paramNames = extractRouteParams(routePath);
      final methodParams = detectHttpMethodHandlers(file.readAsStringSync());
      if (methodParams.isEmpty) {
        continue;
      }
      for (final entry in methodParams.entries) {
        for (final declared in entry.value) {
          if (!paramNames.contains(declared)) {
            final expected =
                paramNames.isEmpty ? 'none' : paramNames.join(', ');
            throw RouteScanException(
              'Error: Route handler ${entry.key} in $rel declares unknown '
              'path parameter "$declared" for $routePath '
              '(available: $expected).',
            );
          }
        }
      }
      discovered.add(
        _DiscoveredFile(
          relativePath: rel,
          routePath: routePath,
          paramNames: paramNames,
          methodParams: methodParams,
        ),
      );
    }

    // Order static segments before dynamic `:param` segments so e.g.
    // `/users/me` is registered before `/users/:id`.
    discovered.sort((a, b) {
      final cmp = compareRoutePaths(a.routePath, b.routePath);
      if (cmp != 0) {
        return cmp;
      }
      return a.relativePath.compareTo(b.relativePath);
    });

    final routeFiles = <RouteFileEntry>[];
    final registrations = <RouteRegistration>[];
    final seen = <String, String>{};

    for (var i = 0; i < discovered.length; i++) {
      final item = discovered[i];
      final alias = 'r_$i';
      final mwChain = _middlewareChainFor(
        item.relativePath,
        sortedMwDirs,
        mwAliasesByDir,
      );
      final methods = item.methodParams.keys.toList(growable: false);
      routeFiles.add(
        RouteFileEntry(
          relativePath: item.relativePath,
          routePath: item.routePath,
          alias: alias,
          methods: methods,
          middlewareAliases: mwChain,
          paramNames: item.paramNames,
          methodParams: item.methodParams,
        ),
      );

      for (final method in methods) {
        final reg = RouteRegistration(
          method: method,
          routePath: item.routePath,
          relativePath: item.relativePath,
          alias: alias,
          middlewareAliases: mwChain,
          paramNames: item.paramNames,
          boundParams: item.methodParams[method] ?? const [],
        );
        final key = reg.conflictKey;
        final existing = seen[key];
        if (existing != null) {
          throw RouteScanException(
            'Error: Duplicate/conflicting route detected: '
            '${method.toUpperCase()} ${reg.routePath} '
            '(${item.relativePath} conflicts with $existing).',
          );
        }
        seen[key] = item.relativePath;
        registrations.add(reg);
      }
    }

    return RouteManifest(
      middlewares: middlewares,
      routeFiles: routeFiles,
      registrations: registrations,
    );
  }
}

class _DiscoveredFile {
  const _DiscoveredFile({
    required this.relativePath,
    required this.routePath,
    required this.paramNames,
    required this.methodParams,
  });

  final String relativePath;
  final String routePath;
  final List<String> paramNames;
  final Map<String, List<String>> methodParams;
}

/// Extracts dynamic `:param` names from [routePath] in order.
///
/// - `/users/:id` -> `['id']`
/// - `/users/:userId/posts/:postId` -> `['userId', 'postId']`
/// - `/users/me` -> `[]`
List<String> extractRouteParams(String routePath) {
  return _splitRouteSegments(routePath)
      .where((s) => s.startsWith(':') && s.length > 1)
      .map((s) => s.substring(1))
      .toList(growable: false);
}

/// Converts a normalized `routes/...` file path to a Skein URL path pattern.
///
/// - `routes/index.dart` -> `/`
/// - `routes/users/index.dart` -> `/users`
/// - `routes/users/[id].dart` -> `/users/:id`
String filePathToRoutePath(String relativePath) {
  var path = _normalizePath(relativePath);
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
    if (s.startsWith('[') && s.endsWith(']') && s.length > 2) {
      return ':${s.substring(1, s.length - 1)}';
    }
    return s;
  });
  return '/${mapped.join('/')}';
}

/// Detects top-level HTTP method handler functions declared in [source]
/// along with any named `String` path parameters they declare.
///
/// Ignores line (`//`) and block (`/* */`) comments. Returns entries ordered
/// by [supportedHttpMethods].
Map<String, List<String>> detectHttpMethodHandlers(String source) {
  final stripped = _stripComments(source);
  final found = <String, List<String>>{};
  for (final method in supportedHttpMethods) {
    final pattern = RegExp(
      r'^Future<SkeinResponse>\s+' + method + r'\s*\(',
      multiLine: true,
    );
    final match = pattern.firstMatch(stripped);
    if (match == null) {
      continue;
    }
    final paramList = _extractParenthesized(stripped, match.end - 1);
    found[method] = _extractNamedStringParams(paramList);
  }
  return found;
}

/// Detects top-level HTTP method handler functions declared in [source].
///
/// Ignores line (`//`) and block (`/* */`) comments. Returns method names in
/// canonical order from [supportedHttpMethods].
List<String> detectHttpMethods(String source) =>
    detectHttpMethodHandlers(source).keys.toList(growable: false);

String _extractParenthesized(String source, int openParenIndex) {
  var depth = 0;
  for (var i = openParenIndex; i < source.length; i++) {
    final ch = source[i];
    if (ch == '(') {
      depth++;
    } else if (ch == ')') {
      depth--;
      if (depth == 0) {
        return source.substring(openParenIndex + 1, i);
      }
    }
  }
  return '';
}

List<String> _extractNamedStringParams(String paramList) {
  final start = paramList.indexOf('{');
  final end = paramList.lastIndexOf('}');
  if (start == -1 || end == -1 || end <= start) {
    return const [];
  }
  final namedBlock = paramList.substring(start + 1, end);
  final matches = RegExp(
    r'\b(?:required\s+)?String\??\s+([a-zA-Z_][a-zA-Z0-9_]*)',
  ).allMatches(namedBlock);
  return matches.map((m) => m.group(1)!).toList(growable: false);
}

/// Compares two route paths so static segments always precede `:param`
/// segments at the same index, ensuring deterministic and intuitive matching.
int compareRoutePaths(String a, String b) {
  final sa = _splitRouteSegments(a);
  final sb = _splitRouteSegments(b);
  final minLen = sa.length < sb.length ? sa.length : sb.length;
  for (var i = 0; i < minLen; i++) {
    final pa = sa[i];
    final pb = sb[i];
    if (pa == pb) {
      continue;
    }
    final aDynamic = pa.startsWith(':');
    final bDynamic = pb.startsWith(':');
    if (aDynamic != bDynamic) {
      return aDynamic ? 1 : -1;
    }
    return pa.compareTo(pb);
  }
  return sa.length.compareTo(sb.length);
}

List<String> _middlewareChainFor(
  String rel,
  List<String> sortedMwDirs,
  Map<String, String> mwAliasesByDir,
) {
  final chain = <String>[];
  for (final dir in sortedMwDirs) {
    if (rel == dir || rel.startsWith('$dir/')) {
      chain.add(mwAliasesByDir[dir]!);
    }
  }
  return chain;
}

List<String> _splitRouteSegments(String routePath) =>
    routePath.split('/').where((s) => s.isNotEmpty).toList(growable: false);

String _normalizePath(String path) => path.replaceAll('\\', '/');

String _parentDir(String rel) {
  final idx = rel.lastIndexOf('/');
  return idx == -1 ? '' : rel.substring(0, idx);
}

String _relativeFrom(String root, String absolute) {
  final prefix = root.endsWith('/') ? root : '$root/';
  if (absolute.startsWith(prefix)) {
    return absolute.substring(prefix.length);
  }
  return absolute;
}

String _stripComments(String source) {
  final withoutBlock = source.replaceAll(
    RegExp(r'/\*[\s\S]*?\*/'),
    '',
  );
  return withoutBlock.replaceAll(
    RegExp(r'//.*$', multiLine: true),
    '',
  );
}
