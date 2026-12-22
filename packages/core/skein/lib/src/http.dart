import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'cancellation.dart';
import 'container.dart';
import 'context.dart';
import 'errors.dart';
import 'logging.dart';
import 'request_worker.dart';
import 'worker.dart';

/// Handles a [SkeinRequest] and produces a [SkeinResponse].
typedef Handler = FutureOr<SkeinResponse> Function(SkeinRequest request);

/// Wraps a [Handler] to inspect or transform requests and responses.
typedef Middleware = Handler Function(Handler next);

/// Wrapper around `dart:io`'s [HttpRequest] with bounded body reading,
/// slow-read timeout protection, route parameters, [RequestContext], and
/// access to the application [Container].
class SkeinRequest {
  /// Creates a [SkeinRequest].
  SkeinRequest({
    required this.raw,
    required this.container,
    required int maxBodyBytes,
    Duration bodyReadTimeout = const Duration(seconds: 15),
    RequestContext? context,
    Map<String, String> params = const {},
  })  : _maxBodyBytes = maxBodyBytes,
        _bodyReadTimeout = bodyReadTimeout,
        context = context ??
            RequestContext(
              requestId: 'unbound',
              startedAt: DateTime.now().toUtc(),
              deadline: RequestDeadline.fromTimeout(
                const Duration(seconds: 30),
              ),
              cancellationToken: CancellationTokenSource().token,
              logger: const ScopedLogger(sink: NoopLogger()),
            ),
        params = Map.unmodifiable(params);

  /// The underlying `dart:io` [HttpRequest].
  final HttpRequest raw;

  /// The application dependency [Container].
  final Container container;

  /// Per-request metadata, deadline, cancellation token, logger, and attributes.
  final RequestContext context;

  /// Route parameters extracted from the matched path (for example `id`).
  final Map<String, String> params;

  final int _maxBodyBytes;
  final Duration _bodyReadTimeout;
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

  /// Convenience shortcut to [RequestContext.requestId].
  String get requestId => context.requestId;

  /// Convenience shortcut to [RequestContext.cancellationToken].
  CancellationToken get cancellationToken => context.cancellationToken;

  /// A request-scoped [RequestWorker] backed by the owning application's
  /// [Worker] pool. Automatically enforces [RequestContext.cancellationToken]
  /// and caps execution timeout by [RequestContext.deadline].
  RequestWorker get worker {
    final pool = container.tryGet<Worker>();
    if (pool == null) {
      throw StateError(
        'No Worker registered in Container. Create requests via SkeinApp or '
        'register a Worker singleton in test setup.',
      );
    }
    return RequestWorker(pool, context.deadline, context.cancellationToken);
  }

  /// Returns a single route parameter by [name], or `null` if absent.
  String? param(String name) => params[name];

  /// Opens a bounded stream over the request body while enforcing [maxBytes]
  /// (defaults to the app's configured `maxBodyBytes`), slow-read [timeout]
  /// (defaults to the app's `bodyReadTimeout`), and [cancellationToken].
  ///
  /// Useful for streaming large uploads directly to temporary storage without
  /// buffering the full payload in Dart heap memory.
  Stream<Uint8List> openBodyStream({
    int? maxBytes,
    Duration? timeout,
  }) {
    final limit = maxBytes ?? _maxBodyBytes;
    final readTimeout = timeout ?? _bodyReadTimeout;

    if (_cachedBody != null) {
      if (_cachedBody!.length > limit) {
        return Stream<Uint8List>.error(PayloadTooLargeException(limit));
      }
      return Stream<Uint8List>.value(_cachedBody!);
    }

    late final StreamController<Uint8List> controller;
    StreamSubscription<Uint8List>? sub;
    Timer? timer;
    void Function()? cancelUnsub;
    var total = 0;

    void cleanup() {
      timer?.cancel();
      cancelUnsub?.call();
      final currentSub = sub;
      sub = null;
      if (currentSub != null) {
        currentSub.pause();
        unawaited(Future<void>.delayed(Duration.zero, currentSub.cancel));
      }
    }

    void fail(Object error, [StackTrace? stackTrace]) {
      timer?.cancel();
      cancelUnsub?.call();
      final currentSub = sub;
      sub = null;
      if (currentSub != null) {
        currentSub.pause();
        unawaited(Future<void>.delayed(Duration.zero, currentSub.cancel));
      }
      if (!controller.isClosed) {
        controller.addError(error, stackTrace);
        unawaited(controller.close());
      }
    }

    controller = StreamController<Uint8List>(
      onListen: () {
        if (context.cancellationToken.isCancelled) {
          fail(
            OperationCancelledException(context.cancellationToken.reason!),
          );
          return;
        }

        final contentLength = raw.contentLength;
        if (contentLength > limit) {
          fail(PayloadTooLargeException(limit));
          return;
        }

        timer = Timer(readTimeout, () {
          fail(
            const RequestTimeoutException(
              'Timed out while reading request body.',
            ),
          );
        });

        cancelUnsub = context.cancellationToken.onCancel((reason) {
          fail(OperationCancelledException(reason));
        });

        sub = raw.listen(
          (chunk) {
            total += chunk.length;
            if (total > limit) {
              fail(PayloadTooLargeException(limit));
              return;
            }
            if (!controller.isClosed) {
              controller.add(chunk);
            }
          },
          onDone: () {
            timer?.cancel();
            cancelUnsub?.call();
            sub = null;
            if (!controller.isClosed) {
              unawaited(controller.close());
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            fail(error, stackTrace);
          },
          cancelOnError: true,
        );
      },
      onPause: () => sub?.pause(),
      onResume: () => sub?.resume(),
      onCancel: cleanup,
    );

    return controller.stream;
  }

  /// Reads the request body bytes while enforcing the configured size limit
  /// (or optional per-route [maxBytes] override) and slow-read [timeout].
  ///
  /// Throws [PayloadTooLargeException] if the body exceeds the limit,
  /// [RequestTimeoutException] if reading exceeds the timeout, or
  /// [OperationCancelledException] if [cancellationToken] is cancelled.
  Future<Uint8List> readBytes({
    int? maxBytes,
    Duration? timeout,
  }) async {
    final limit = maxBytes ?? _maxBodyBytes;
    if (_cachedBody != null) {
      if (_cachedBody!.length > limit) {
        throw PayloadTooLargeException(limit);
      }
      return _cachedBody!;
    }

    final builder = BytesBuilder(copy: false);
    await for (final chunk
        in openBodyStream(maxBytes: limit, timeout: timeout)) {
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
      bodyReadTimeout: _bodyReadTimeout,
      context: context,
      params: params,
    );
    copy._cachedBody = _cachedBody;
    return copy;
  }

  /// Returns a copy of this request with an updated [RequestContext].
  SkeinRequest withContext(RequestContext nextContext) {
    final copy = SkeinRequest(
      raw: raw,
      container: container,
      maxBodyBytes: _maxBodyBytes,
      bodyReadTimeout: _bodyReadTimeout,
      context: nextContext,
      params: params,
    );
    copy._cachedBody = _cachedBody;
    return copy;
  }
}

/// Immutable HTTP response returned by a [Handler].
class SkeinResponse {
  /// Creates a buffered [SkeinResponse].
  SkeinResponse({
    this.statusCode = HttpStatus.ok,
    Map<String, String>? headers,
    List<int>? bodyBytes,
  })  : headers = Map.unmodifiable(headers ?? const {}),
        bodyBytes = Uint8List.fromList(bodyBytes ?? const []),
        bodyStream = null,
        isUpgraded = false;

  /// Creates a streaming [SkeinResponse] without buffering the full payload in
  /// memory.
  SkeinResponse.stream(
    Stream<List<int>> stream, {
    this.statusCode = HttpStatus.ok,
    Map<String, String>? headers,
  })  : headers = Map.unmodifiable(headers ?? const {}),
        bodyBytes = Uint8List(0),
        bodyStream = stream,
        isUpgraded = false;

  /// Creates a sentinel response indicating the handler took ownership of
  /// [SkeinRequest.raw] (for example via `WebSocketTransformer.upgrade`) and
  /// that `SkeinApp` must not write headers, status code, or body bytes.
  SkeinResponse.upgraded()
      : statusCode = HttpStatus.switchingProtocols,
        headers = const {},
        bodyBytes = Uint8List(0),
        bodyStream = null,
        isUpgraded = true;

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

  /// Creates a raw binary response with the given [contentType].
  factory SkeinResponse.bytes(
    List<int> bodyBytes, {
    required String contentType,
    int statusCode = HttpStatus.ok,
    Map<String, String>? headers,
  }) {
    return SkeinResponse(
      statusCode: statusCode,
      headers: {
        HttpHeaders.contentTypeHeader: contentType,
        ...?headers,
      },
      bodyBytes: bodyBytes,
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

  /// Creates an RFC 9457 Problem Details response (`application/problem+json`).
  factory SkeinResponse.problem(
    ProblemDetails problem, {
    Map<String, String>? headers,
  }) {
    return problem.toResponse(headers: headers);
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

  /// Raw buffered response body bytes.
  final Uint8List bodyBytes;

  /// Optional streaming response body. When non-null, takes precedence over
  /// [bodyBytes].
  final Stream<List<int>>? bodyStream;

  /// Whether the underlying HTTP connection was upgraded or hijacked by the
  /// handler (for example via [SkeinResponse.upgraded]).
  ///
  /// When `true`, `SkeinApp` skips writing HTTP headers and body bytes.
  final bool isUpgraded;

  /// Returns a copy of this response with additional or overridden [headers].
  ///
  /// Returns `this` unchanged when [isUpgraded] is `true`.
  SkeinResponse withHeaders(Map<String, String> extraHeaders) {
    if (isUpgraded) {
      return this;
    }
    if (bodyStream != null) {
      return SkeinResponse.stream(
        bodyStream!,
        statusCode: statusCode,
        headers: {...headers, ...extraHeaders},
      );
    }
    return SkeinResponse(
      statusCode: statusCode,
      headers: {...headers, ...extraHeaders},
      bodyBytes: bodyBytes,
    );
  }
}
