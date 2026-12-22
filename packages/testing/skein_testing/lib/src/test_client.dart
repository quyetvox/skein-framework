import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:skein/skein.dart';

/// Response returned by [SkeinTestClient].
class SkeinTestResponse {
  /// Creates a [SkeinTestResponse].
  SkeinTestResponse({
    required this.statusCode,
    required this.headers,
    Uint8List? bodyBytes,
    String? body,
  })  : bodyBytes = bodyBytes ??
            (body != null
                ? Uint8List.fromList(utf8.encode(body))
                : Uint8List(0)),
        _body = body;

  /// HTTP status code.
  final int statusCode;

  /// Lowercase-keyed response headers.
  final Map<String, String> headers;

  /// Raw response body bytes.
  final Uint8List bodyBytes;

  final String? _body;

  /// Decoded UTF-8 response body.
  String get body => _body ?? utf8.decode(bodyBytes, allowMalformed: true);

  /// Returns a response header by case-insensitive [name].
  String? header(String name) => headers[name.toLowerCase()];

  /// Decodes [body] as JSON.
  Object? json() => jsonDecode(body);

  /// Decodes [body] as a JSON object map.
  Map<String, Object?> jsonMap() => json() as Map<String, Object?>;
}

/// Lightweight HTTP test client bound to an isolated [SkeinApp] on an
/// ephemeral port (`0`).
class SkeinTestClient {
  SkeinTestClient._(this.app, this._server, this._client);

  /// The underlying [SkeinApp] under test.
  final SkeinApp app;

  final HttpServer _server;
  final HttpClient _client;

  /// Ephemeral loopback port bound by the test server.
  int get port => _server.port;

  /// Starts [app] on an ephemeral loopback port and returns a [SkeinTestClient].
  static Future<SkeinTestClient> start(SkeinApp app) async {
    final server = await app.start(port: 0);
    return SkeinTestClient._(app, server, HttpClient());
  }

  /// Sends a `GET` request to [path].
  Future<SkeinTestResponse> get(
    String path, {
    Map<String, String> headers = const {},
  }) =>
      send('GET', path, headers: headers);

  /// Sends a `POST` request to [path] with optional [jsonBody], [body], or [bodyBytes].
  Future<SkeinTestResponse> post(
    String path, {
    Object? jsonBody,
    String? body,
    List<int>? bodyBytes,
    Map<String, String> headers = const {},
  }) =>
      send(
        'POST',
        path,
        jsonBody: jsonBody,
        body: body,
        bodyBytes: bodyBytes,
        headers: headers,
      );

  /// Sends a `PUT` request to [path].
  Future<SkeinTestResponse> put(
    String path, {
    Object? jsonBody,
    String? body,
    List<int>? bodyBytes,
    Map<String, String> headers = const {},
  }) =>
      send(
        'PUT',
        path,
        jsonBody: jsonBody,
        body: body,
        bodyBytes: bodyBytes,
        headers: headers,
      );

  /// Sends a `PATCH` request to [path].
  Future<SkeinTestResponse> patch(
    String path, {
    Object? jsonBody,
    String? body,
    List<int>? bodyBytes,
    Map<String, String> headers = const {},
  }) =>
      send(
        'PATCH',
        path,
        jsonBody: jsonBody,
        body: body,
        bodyBytes: bodyBytes,
        headers: headers,
      );

  /// Sends a `DELETE` request to [path].
  Future<SkeinTestResponse> delete(
    String path, {
    Map<String, String> headers = const {},
  }) =>
      send('DELETE', path, headers: headers);

  /// Sends an HTTP request with [method] and [path].
  Future<SkeinTestResponse> send(
    String method,
    String path, {
    Object? jsonBody,
    String? body,
    List<int>? bodyBytes,
    Map<String, String> headers = const {},
  }) async {
    final uri =
        Uri.parse('http://${_server.address.host}:${_server.port}$path');
    final req = await _client.openUrl(method, uri);

    for (final entry in headers.entries) {
      req.headers.set(entry.key, entry.value);
    }

    if (jsonBody != null) {
      req.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/json; charset=utf-8',
      );
      req.write(jsonEncode(jsonBody));
    } else if (bodyBytes != null) {
      req.contentLength = bodyBytes.length;
      req.add(bodyBytes);
    } else if (body != null) {
      req.write(body);
    }

    final res = await req.close();
    final builder = BytesBuilder(copy: false);
    await for (final chunk in res) {
      builder.add(chunk);
    }
    final responseBytes = builder.takeBytes();
    final responseHeaders = <String, String>{};
    res.headers.forEach((name, values) {
      responseHeaders[name.toLowerCase()] = values.join(', ');
    });

    return SkeinTestResponse(
      statusCode: res.statusCode,
      headers: Map.unmodifiable(responseHeaders),
      bodyBytes: responseBytes,
    );
  }

  /// Closes the HTTP client and shuts down [app].
  Future<void> close({bool force = true}) async {
    _client.close(force: force);
    await app.close(force: force);
  }
}
