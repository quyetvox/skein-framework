import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'container.dart';

/// Handles a [SkeinRequest] and produces a [SkeinResponse].
typedef Handler = FutureOr<SkeinResponse> Function(SkeinRequest request);

/// Wraps a [Handler] to inspect or transform requests and responses.
typedef Middleware = Handler Function(Handler next);

/// Thrown when a request body exceeds [SkeinConfig.maxBodyBytes].
class PayloadTooLargeException implements Exception {
  /// Creates a [PayloadTooLargeException] for the given [maxBytes] limit.
  const PayloadTooLargeException(this.maxBytes);

  /// The configured maximum body size in bytes.
  final int maxBytes;

  @override
  String toString() => 'PayloadTooLargeException: exceeds $maxBytes bytes.';
}

/// Thrown when a request payload cannot be parsed as expected.
class BadRequestException implements Exception {
  /// Creates a [BadRequestException] with a client-safe [message].
  const BadRequestException(this.message);

  /// Description of the malformed input.
  final String message;

  @override
  String toString() => 'BadRequestException: $message';
}

/// Wrapper around `dart:io`'s [HttpRequest] with bounded body reading and
/// access to route parameters and the application [Container].
class SkeinRequest {
  /// Creates a [SkeinRequest].
  SkeinRequest({
    required this.raw,
    required this.container,
    required int maxBodyBytes,
    Map<String, String> params = const {},
  })  : _maxBodyBytes = maxBodyBytes,
        params = Map.unmodifiable(params);

  /// The underlying `dart:io` [HttpRequest].
  final HttpRequest raw;

  /// The application dependency [Container].
  final Container container;

  /// Route parameters extracted from the matched path (for example `id`).
  final Map<String, String> params;

  final int _maxBodyBytes;
  Uint8List? _cachedBody;

  /// HTTP method in uppercase (for example `GET`, `POST`).
  String get method => raw.method.toUpperCase();

  /// Request URI.
  Uri get uri => raw.uri;

  /// Request path.
  String get path => raw.uri.path;

  /// Query parameters parsed from [uri].
  Map<String, String> get query => raw.uri.queryParameters;

  /// Request headers.
  HttpHeaders get headers => raw.headers;

  /// Returns a single route parameter by [name], or `null` if absent.
  String? param(String name) => params[name];

  /// Reads the request body bytes while enforcing the configured size limit.
  ///
  /// Throws [PayloadTooLargeException] if the body exceeds the limit.
  Future<Uint8List> readBytes() async {
    if (_cachedBody != null) {
      return _cachedBody!;
    }

    final contentLength = raw.contentLength;
    if (contentLength > _maxBodyBytes) {
      throw PayloadTooLargeException(_maxBodyBytes);
    }

    final builder = BytesBuilder(copy: false);
    var total = 0;
    await for (final chunk in raw) {
      total += chunk.length;
      if (total > _maxBodyBytes) {
        throw PayloadTooLargeException(_maxBodyBytes);
      }
      builder.add(chunk);
    }

    final bytes = builder.takeBytes();
    _cachedBody = bytes;
    return bytes;
  }

  /// Reads the request body as a UTF-8 string.
  Future<String> readText() async {
    final bytes = await readBytes();
    try {
      return utf8.decode(bytes);
    } on FormatException {
      throw const BadRequestException('Invalid UTF-8 body.');
    }
  }

  /// Reads and decodes the request body as JSON.
  ///
  /// Throws [BadRequestException] if the body is not valid JSON.
  Future<Object?> readJson() async {
    final text = await readText();
    try {
      return jsonDecode(text);
    } on FormatException {
      throw const BadRequestException('Invalid JSON body.');
    }
  }

  /// Returns a copy of this request with updated route [params].
  SkeinRequest withParams(Map<String, String> params) {
    final copy = SkeinRequest(
      raw: raw,
      container: container,
      maxBodyBytes: _maxBodyBytes,
      params: params,
    );
    copy._cachedBody = _cachedBody;
    return copy;
  }
}

/// Immutable HTTP response returned by a [Handler].
class SkeinResponse {
  /// Creates a [SkeinResponse].
  SkeinResponse({
    this.statusCode = HttpStatus.ok,
    Map<String, String>? headers,
    List<int>? bodyBytes,
  })  : headers = Map.unmodifiable(headers ?? const {}),
        bodyBytes = Uint8List.fromList(bodyBytes ?? const []);

  /// Creates a plain-text UTF-8 response.
  factory SkeinResponse.text(
    String body, {
    int statusCode = HttpStatus.ok,
    Map<String, String>? headers,
  }) {
    return SkeinResponse(
      statusCode: statusCode,
      headers: {
        HttpHeaders.contentTypeHeader: 'text/plain; charset=utf-8',
        ...?headers,
      },
      bodyBytes: utf8.encode(body),
    );
  }

  /// Creates a JSON-encoded UTF-8 response.
  factory SkeinResponse.json(
    Object? data, {
    int statusCode = HttpStatus.ok,
    Map<String, String>? headers,
  }) {
    return SkeinResponse(
      statusCode: statusCode,
      headers: {
        HttpHeaders.contentTypeHeader: 'application/json; charset=utf-8',
        ...?headers,
      },
      bodyBytes: utf8.encode(jsonEncode(data)),
    );
  }

  /// Creates an empty `204 No Content` response.
  factory SkeinResponse.noContent({Map<String, String>? headers}) {
    return SkeinResponse(
      statusCode: HttpStatus.noContent,
      headers: headers,
    );
  }

  /// HTTP status code.
  final int statusCode;

  /// Response headers.
  final Map<String, String> headers;

  /// Raw response body bytes.
  final Uint8List bodyBytes;

  /// Returns a copy of this response with additional or overridden [headers].
  SkeinResponse withHeaders(Map<String, String> extraHeaders) {
    return SkeinResponse(
      statusCode: statusCode,
      headers: {...headers, ...extraHeaders},
      bodyBytes: bodyBytes,
    );
  }
}
