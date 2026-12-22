import 'dart:io';

import 'package:skein/skein.dart';

import 'mime_types.dart';

/// Configuration for serving static files from [rootDir].
class StaticFilesConfig {
  /// Creates a [StaticFilesConfig].
  StaticFilesConfig({
    required this.rootDir,
    String urlPrefix = '/',
    this.indexFile = 'index.html',
    this.spaFallback = false,
    this.allowDotfiles = false,
    this.cacheControl = 'public, max-age=3600',
    this.indexCacheControl = 'no-cache',
    this.excludePrefixes = const [],
    this.mimeOverrides = const {},
  }) : urlPrefix = _normalizePrefix(urlPrefix) {
    for (final prefix in excludePrefixes) {
      if (!prefix.startsWith('/')) {
        throw ArgumentError.value(
          prefix,
          'excludePrefixes',
          'Each excluded prefix must start with "/".',
        );
      }
    }
  }

  /// Directory on disk containing static files to serve.
  final String rootDir;

  /// URL prefix under which static files are served (defaults to `'/'`).
  final String urlPrefix;

  /// Default file served for directory requests and [spaFallback] (set to
  /// `null` to disable).
  final String? indexFile;

  /// When `true`, unmatched `GET`/`HEAD` requests (404 from downstream) fall
  /// back to serving [indexFile] for Single-Page Applications.
  final bool spaFallback;

  /// When `false` (default), any path segment starting with `.` (such as
  /// `.env` or `.git`) is refused.
  final bool allowDotfiles;

  /// `Cache-Control` header applied to non-HTML static assets.
  final String cacheControl;

  /// `Cache-Control` header applied to HTML files and SPA fallback responses.
  final String indexCacheControl;

  /// URL prefixes never intercepted by static serving or SPA fallback
  /// (for example `['/api', '/healthz', '/readyz', '/metrics']`).
  final List<String> excludePrefixes;

  /// Optional extension-to-MIME-type overrides (keys lower-case with leading
  /// dot, e.g. `'.webmanifest': 'application/manifest+json'`).
  final Map<String, String> mimeOverrides;

  static String _normalizePrefix(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed == '/') {
      return '/';
    }
    if (!trimmed.startsWith('/')) {
      throw ArgumentError.value(raw, 'urlPrefix', 'Must start with "/".');
    }
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }
}

/// Secure-by-default static file handler middleware for [SkeinApp].
class StaticFilesHandler {
  /// Creates a [StaticFilesHandler] backed by [config].
  ///
  /// Throws [ArgumentError] if [StaticFilesConfig.rootDir] does not exist.
  StaticFilesHandler(this.config)
      : _canonicalRoot = _resolveRoot(config.rootDir);

  /// Active static files configuration.
  final StaticFilesConfig config;
  final String _canonicalRoot;

  static String _resolveRoot(String rootDir) {
    final dir = Directory(rootDir);
    if (!dir.existsSync()) {
      throw ArgumentError.value(
        rootDir,
        'rootDir',
        'Static root directory does not exist.',
      );
    }
    return dir.resolveSymbolicLinksSync();
  }

  /// Returns a Skein [Middleware] serving static files before delegating
  /// unmatched requests to `next`.
  Middleware get middleware {
    return (next) {
      return (req) async {
        final method = req.method.toUpperCase();
        if (method != 'GET' && method != 'HEAD') {
          return next(req);
        }

        final path = req.path;
        if (_isExcluded(path)) {
          return next(req);
        }

        final relative = _stripPrefix(path);
        if (relative == null) {
          return next(req);
        }

        final segments = _parseSafeSegments(relative);
        if (segments == null) {
          // Malicious or invalid path segment (traversal, NUL, dotfile, etc.).
          return next(req);
        }

        final file = _resolveFile(segments);
        if (file != null) {
          return _serveFile(req, file, isHead: method == 'HEAD');
        }

        if (!config.spaFallback || config.indexFile == null) {
          return next(req);
        }

        try {
          final response = await next(req);
          if (response.statusCode != HttpStatus.notFound) {
            return response;
          }
        } on NotFoundException {
          // Fall through to SPA index.html below.
        }

        final index = _resolveFile([config.indexFile!]);
        if (index == null) {
          throw const NotFoundException('Resource not found.');
        }
        return _serveFile(
          req,
          index,
          isHead: method == 'HEAD',
          forceIndexCacheControl: true,
        );
      };
    };
  }

  bool _isExcluded(String path) {
    for (final prefix in config.excludePrefixes) {
      if (prefix == '/') {
        return true;
      }
      if (path == prefix || path.startsWith('$prefix/')) {
        return true;
      }
    }
    return false;
  }

  String? _stripPrefix(String path) {
    final prefix = config.urlPrefix;
    if (prefix == '/') {
      return path;
    }
    if (path == prefix) {
      return '/';
    }
    if (path.startsWith('$prefix/')) {
      return path.substring(prefix.length);
    }
    return null;
  }

  /// Decodes and validates URL path segments. Returns `null` if any segment
  /// attempts traversal, contains control characters/backslashes, or is a
  /// disallowed dotfile.
  List<String>? _parseSafeSegments(String relativePath) {
    final rawSegments = relativePath.split('/');
    final result = <String>[];

    for (final raw in rawSegments) {
      if (raw.isEmpty) {
        continue;
      }
      final String decoded;
      try {
        decoded = Uri.decodeComponent(raw);
      } on ArgumentError {
        return null;
      }

      if (decoded.isEmpty ||
          decoded == '.' ||
          decoded == '..' ||
          decoded.contains('\u0000') ||
          decoded.contains('/') ||
          decoded.contains(r'\')) {
        return null;
      }
      if (!config.allowDotfiles && decoded.startsWith('.')) {
        return null;
      }
      result.add(decoded);
    }

    return result;
  }

  File? _resolveFile(List<String> segments) {
    final candidatePath = segments.isEmpty
        ? _canonicalRoot
        : '$_canonicalRoot${Platform.pathSeparator}${segments.join(Platform.pathSeparator)}';

    final type = FileSystemEntity.typeSync(candidatePath, followLinks: true);
    String targetPath = candidatePath;

    if (type == FileSystemEntityType.directory) {
      if (config.indexFile == null) {
        return null;
      }
      targetPath = '$candidatePath${Platform.pathSeparator}${config.indexFile}';
      if (FileSystemEntity.typeSync(targetPath, followLinks: true) !=
          FileSystemEntityType.file) {
        return null;
      }
    } else if (type != FileSystemEntityType.file) {
      return null;
    }

    final String resolved;
    try {
      resolved = File(targetPath).resolveSymbolicLinksSync();
    } on FileSystemException {
      return null;
    }

    // Enforce canonical containment to block symlink escapes and sibling
    // prefix confusion (e.g. /app/public vs /app/public-secret).
    if (resolved != _canonicalRoot &&
        !resolved.startsWith('$_canonicalRoot${Platform.pathSeparator}')) {
      return null;
    }

    return File(resolved);
  }

  SkeinResponse _serveFile(
    SkeinRequest req,
    File file, {
    required bool isHead,
    bool forceIndexCacheControl = false,
  }) {
    final stat = file.statSync();
    final etag =
        '"${stat.size.toRadixString(16)}-${stat.modified.millisecondsSinceEpoch.toRadixString(16)}"';
    final isHtml = file.path.toLowerCase().endsWith('.html') ||
        file.path.toLowerCase().endsWith('.htm');
    final cacheControl = (forceIndexCacheControl || isHtml)
        ? config.indexCacheControl
        : config.cacheControl;

    final ifNoneMatch = req.headers.value(HttpHeaders.ifNoneMatchHeader);
    if (_etagMatches(ifNoneMatch, etag)) {
      return SkeinResponse(
        statusCode: HttpStatus.notModified,
        headers: {
          HttpHeaders.etagHeader: etag,
          HttpHeaders.cacheControlHeader: cacheControl,
        },
      );
    }

    final contentType = mimeTypeForPath(
      file.path,
      overrides: config.mimeOverrides,
    );
    final headers = <String, String>{
      HttpHeaders.contentTypeHeader: contentType,
      HttpHeaders.contentLengthHeader: '${stat.size}',
      HttpHeaders.etagHeader: etag,
      HttpHeaders.cacheControlHeader: cacheControl,
    };

    if (isHead) {
      return SkeinResponse(
        statusCode: HttpStatus.ok,
        headers: headers,
      );
    }

    return SkeinResponse.stream(
      file.openRead(),
      statusCode: HttpStatus.ok,
      headers: headers,
    );
  }

  static bool _etagMatches(String? headerValue, String etag) {
    if (headerValue == null || headerValue.isEmpty) {
      return false;
    }
    for (final candidate in headerValue.split(',')) {
      final token = candidate.trim();
      if (token == '*' || token == etag || token == 'W/$etag') {
        return true;
      }
    }
    return false;
  }
}
