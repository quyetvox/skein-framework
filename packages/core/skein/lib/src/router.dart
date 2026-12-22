import 'errors.dart';
import 'http.dart';

class _RouteEntry {
  _RouteEntry({
    required this.method,
    required this.pattern,
    required this.segments,
    required this.handler,
  });

  final String method;
  final String pattern;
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

/// Scoped view over a [Router] that applies a path [prefix] and group-level
/// [middleware] to all registered routes.
class RouterGroup {
  RouterGroup._(this._router, this._prefix, this._middleware);

  final Router _router;
  final String _prefix;
  final List<Middleware> _middleware;

  /// Registers a route under this group's prefix and middleware.
  void add(
    String method,
    String path,
    Handler handler, {
    List<Middleware> middleware = const [],
  }) {
    _router.add(
      method,
      _joinPaths(_prefix, path),
      handler,
      middleware: [..._middleware, ...middleware],
    );
  }

  /// Registers a `GET` route in this group.
  void get(
    String path,
    Handler handler, {
    List<Middleware> middleware = const [],
  }) =>
      add('GET', path, handler, middleware: middleware);

  /// Registers a `POST` route in this group.
  void post(
    String path,
    Handler handler, {
    List<Middleware> middleware = const [],
  }) =>
      add('POST', path, handler, middleware: middleware);

  /// Registers a `PUT` route in this group.
  void put(
    String path,
    Handler handler, {
    List<Middleware> middleware = const [],
  }) =>
      add('PUT', path, handler, middleware: middleware);

  /// Registers a `PATCH` route in this group.
  void patch(
    String path,
    Handler handler, {
    List<Middleware> middleware = const [],
  }) =>
      add('PATCH', path, handler, middleware: middleware);

  /// Registers a `DELETE` route in this group.
  void delete(
    String path,
    Handler handler, {
    List<Middleware> middleware = const [],
  }) =>
      add('DELETE', path, handler, middleware: middleware);

  /// Defines a nested route group.
  void group(
    String prefix,
    void Function(RouterGroup group) define, {
    List<Middleware> middleware = const [],
  }) {
    define(
      RouterGroup._(
        _router,
        _joinPaths(_prefix, prefix),
        [..._middleware, ...middleware],
      ),
    );
  }

  static String _joinPaths(String left, String right) {
    final a = left.trim().replaceAll(RegExp(r'^/+|/+$'), '');
    final b = right.trim().replaceAll(RegExp(r'^/+|/+$'), '');
    if (a.isEmpty) {
      return '/$b';
    }
    if (b.isEmpty) {
      return '/$a';
    }
    return '/$a/$b';
  }
}

/// Explicit HTTP router supporting static segments, `:param` placeholders,
/// route groups, and route-level middleware.
class Router {
  final List<_RouteEntry> _routes = [];

  /// Registers a route for the given HTTP [method] and [path] with optional
  /// route-level [middleware].
  void add(
    String method,
    String path,
    Handler handler, {
    List<Middleware> middleware = const [],
  }) {
    var wrapped = handler;
    for (final mw in middleware.reversed) {
      wrapped = mw(wrapped);
    }

    final segments = _splitPath(path);
    final normalizedPattern = segments.isEmpty ? '/' : '/${segments.join('/')}';
    _routes.add(
      _RouteEntry(
        method: method.toUpperCase(),
        pattern: normalizedPattern,
        segments: segments,
        handler: wrapped,
      ),
    );
  }

  /// Registers a `GET` route.
  void get(
    String path,
    Handler handler, {
    List<Middleware> middleware = const [],
  }) =>
      add('GET', path, handler, middleware: middleware);

  /// Registers a `POST` route.
  void post(
    String path,
    Handler handler, {
    List<Middleware> middleware = const [],
  }) =>
      add('POST', path, handler, middleware: middleware);

  /// Registers a `PUT` route.
  void put(
    String path,
    Handler handler, {
    List<Middleware> middleware = const [],
  }) =>
      add('PUT', path, handler, middleware: middleware);

  /// Registers a `PATCH` route.
  void patch(
    String path,
    Handler handler, {
    List<Middleware> middleware = const [],
  }) =>
      add('PATCH', path, handler, middleware: middleware);

  /// Registers a `DELETE` route.
  void delete(
    String path,
    Handler handler, {
    List<Middleware> middleware = const [],
  }) =>
      add('DELETE', path, handler, middleware: middleware);

  /// Registers an `OPTIONS` route.
  void options(
    String path,
    Handler handler, {
    List<Middleware> middleware = const [],
  }) =>
      add('OPTIONS', path, handler, middleware: middleware);

  /// Registers a `HEAD` route.
  void head(
    String path,
    Handler handler, {
    List<Middleware> middleware = const [],
  }) =>
      add('HEAD', path, handler, middleware: middleware);

  /// Registers a group of routes sharing [prefix] and [middleware].
  void group(
    String prefix,
    void Function(RouterGroup group) define, {
    List<Middleware> middleware = const [],
  }) {
    define(RouterGroup._(this, prefix, middleware));
  }

  /// Dispatches [request] to the first matching route.
  ///
  /// When a route matches both path and method, [onMatch] (if provided) is
  /// invoked with the normalized route pattern (for example `/users/:id`)
  /// before executing the handler.
  ///
  /// Returns `405 Method Not Allowed` (Problem Details + `Allow` header) if
  /// the path matches another HTTP method, or `404 Not Found` if no route
  /// matches.
  Future<SkeinResponse> handle(
    SkeinRequest request, {
    void Function(String pattern)? onMatch,
  }) async {
    final segments = _splitPath(request.path);
    final allowedMethods = <String>{};

    for (final route in _routes) {
      final params = route.matchPath(segments);
      if (params == null) {
        continue;
      }
      if (route.method == request.method) {
        onMatch?.call(route.pattern);
        return await route.handler(request.withParams(params));
      }
      allowedMethods.add(route.method);
    }

    if (allowedMethods.isNotEmpty) {
      final sorted = allowedMethods.toList()..sort();
      throw MethodNotAllowedException(sorted);
    }

    throw const NotFoundException('Route not found.');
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
