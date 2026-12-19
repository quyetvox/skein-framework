import 'dart:io';

import 'http.dart';

class _RouteEntry {
  _RouteEntry({
    required this.method,
    required this.segments,
    required this.handler,
  });

  final String method;
  final List<String> segments;
  final Handler handler;

  Map<String, String>? matchPath(List<String> pathSegments) {
    if (segments.length != pathSegments.length) {
      return null;
    }

    final params = <String, String>{};
    for (var i = 0; i < segments.length; i++) {
      final pattern = segments[i];
      final actual = pathSegments[i];
      if (pattern.startsWith(':') && pattern.length > 1) {
        params[pattern.substring(1)] = Uri.decodeComponent(actual);
      } else if (pattern != actual) {
        return null;
      }
    }
    return params;
  }
}

/// Explicit HTTP router supporting static segments and `:param` placeholders.
class Router {
  final List<_RouteEntry> _routes = [];

  /// Registers a route for the given HTTP [method] and [path].
  void add(String method, String path, Handler handler) {
    _routes.add(
      _RouteEntry(
        method: method.toUpperCase(),
        segments: _splitPath(path),
        handler: handler,
      ),
    );
  }

  /// Registers a `GET` route.
  void get(String path, Handler handler) => add('GET', path, handler);

  /// Registers a `POST` route.
  void post(String path, Handler handler) => add('POST', path, handler);

  /// Registers a `PUT` route.
  void put(String path, Handler handler) => add('PUT', path, handler);

  /// Registers a `PATCH` route.
  void patch(String path, Handler handler) => add('PATCH', path, handler);

  /// Registers a `DELETE` route.
  void delete(String path, Handler handler) => add('DELETE', path, handler);

  /// Dispatches [request] to the first matching route.
  ///
  /// Returns `405 Method Not Allowed` if the path matches another HTTP method,
  /// or `404 Not Found` if no route matches.
  Future<SkeinResponse> handle(SkeinRequest request) async {
    final segments = _splitPath(request.path);
    final allowedMethods = <String>{};

    for (final route in _routes) {
      final params = route.matchPath(segments);
      if (params == null) {
        continue;
      }
      if (route.method == request.method) {
        return await route.handler(request.withParams(params));
      }
      allowedMethods.add(route.method);
    }

    if (allowedMethods.isNotEmpty) {
      final sorted = allowedMethods.toList()..sort();
      return SkeinResponse.json(
        {'error': 'Method Not Allowed'},
        statusCode: HttpStatus.methodNotAllowed,
        headers: {HttpHeaders.allowHeader: sorted.join(', ')},
      );
    }

    return SkeinResponse.json(
      {'error': 'Not Found'},
      statusCode: HttpStatus.notFound,
    );
  }

  static List<String> _splitPath(String path) {
    final trimmed = path.trim();
    if (trimmed.isEmpty || trimmed == '/') {
      return const [];
    }
    return trimmed
        .split('/')
        .where((segment) => segment.isNotEmpty)
        .toList(growable: false);
  }
}
