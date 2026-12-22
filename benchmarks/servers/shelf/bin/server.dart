import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_router/shelf_router.dart';

const int _maxBodyBytes = 1024 * 1024;
const int _defaultIterations = 20000;
const int _maxIterations = 200000;

const Map<String, String> _securityHeaders = {
  'content-type': 'application/json; charset=utf-8',
  'x-content-type-options': 'nosniff',
  'x-frame-options': 'DENY',
  'referrer-policy': 'no-referrer',
};

Response _json(Object body, {int status = 200}) =>
    Response(status, body: jsonEncode(body), headers: _securityHeaders);

Response _error(int status, String message) =>
    _json({'status': status, 'detail': message}, status: status);

Future<Uint8List?> _readBoundedBytes(Request request) async {
  final contentLength = request.contentLength;
  if (contentLength != null && contentLength > _maxBodyBytes) {
    return null;
  }
  final builder = BytesBuilder(copy: false);
  await for (final chunk in request.read()) {
    if (builder.length + chunk.length > _maxBodyBytes) {
      return null;
    }
    builder.add(chunk);
  }
  return builder.takeBytes();
}

String _pbkdf2Sha256Hex(String password, String salt, int iterations) {
  final hmac = Hmac(sha256, utf8.encode(password));
  final saltBytes = utf8.encode(salt);
  final block = Uint8List(saltBytes.length + 4);
  block.setAll(0, saltBytes);
  block[saltBytes.length + 3] = 1; // block index 1 (32-byte key == 1 SHA-256 block)

  var u = hmac.convert(block).bytes;
  final result = Uint8List.fromList(u);
  for (var i = 1; i < iterations; i++) {
    u = hmac.convert(u).bytes;
    for (var j = 0; j < result.length; j++) {
      result[j] ^= u[j];
    }
  }
  final sb = StringBuffer();
  for (final b in result) {
    sb.write(b.toRadixString(16).padLeft(2, '0'));
  }
  return sb.toString();
}

Future<void> main() async {
  final port = int.tryParse(Platform.environment['PORT'] ?? '8080') ?? 8080;
  final router = Router();

  router.get('/healthz', (Request _) => _json(const {'ok': true}));

  router.get('/v1/items/<id>', (Request req, String id) {
    final trimmed = id.trim();
    if (trimmed.isEmpty) {
      return _error(400, 'Invalid item id.');
    }
    final verbose = req.url.queryParameters['verbose'] == 'true';
    if (verbose) {
      return _json({
        'id': trimmed,
        'name': 'item-$trimmed',
        'priceCents': 1999,
        'inStock': true,
        'tags': const ['backend', 'benchmark', 'dart'],
      });
    }
    return _json({'id': trimmed, 'name': 'item-$trimmed'});
  });

  router.post('/v1/orders', (Request req) async {
    final raw = await _readBoundedBytes(req);
    if (raw == null) {
      return _error(413, 'Request body exceeds limit.');
    }
    final Object? body;
    try {
      body = jsonDecode(utf8.decode(raw));
    } catch (_) {
      return _error(400, 'Invalid JSON body.');
    }
    if (body is! Map<String, Object?>) {
      return _error(400, 'Expected JSON object.');
    }
    final customerId = (body['customerId'] as String?)?.trim() ?? '';
    final sku = (body['sku'] as String?)?.trim() ?? '';
    final quantity = body['quantity'];

    final errors = <String, List<String>>{};
    if (customerId.isEmpty || customerId.length > 64) {
      errors['customerId'] = const ['must be 1..64 characters'];
    }
    if (sku.isEmpty || sku.length > 64) {
      errors['sku'] = const ['must be 1..64 characters'];
    }
    if (quantity is! int || quantity < 1 || quantity > 1000) {
      errors['quantity'] = const ['must be an integer in [1, 1000]'];
    }
    if (errors.isNotEmpty) {
      return _json({'status': 400, 'errors': errors}, status: 400);
    }
    final qty = quantity as int;
    return _json(
      {
        'orderId': 'ord-$customerId-$sku',
        'customerId': customerId,
        'sku': sku,
        'quantity': qty,
        'totalCents': qty * 1999,
        'status': 'created',
      },
      status: 201,
    );
  });

  router.post('/v1/hash', (Request req) async {
    final raw = await _readBoundedBytes(req);
    if (raw == null) {
      return _error(413, 'Request body exceeds limit.');
    }
    final Object? body;
    try {
      body = jsonDecode(utf8.decode(raw));
    } catch (_) {
      return _error(400, 'Invalid JSON body.');
    }
    if (body is! Map<String, Object?>) {
      return _error(400, 'Expected JSON object.');
    }
    final password = (body['password'] as String?) ?? '';
    final salt = (body['salt'] as String?) ?? '';
    final iterations = body['iterations'] is int
        ? body['iterations'] as int
        : _defaultIterations;
    if (password.isEmpty || salt.isEmpty) {
      return _error(400, 'password and salt are required.');
    }
    if (iterations < 1 || iterations > _maxIterations) {
      return _error(400, 'iterations out of range.');
    }
    final hex = _pbkdf2Sha256Hex(password, salt, iterations);
    return _json({
      'algorithm': 'pbkdf2-sha256',
      'hex': hex,
      'iterations': iterations,
    });
  });

  final handler = Pipeline()
      .addMiddleware((inner) => (req) async {
            try {
              final res = await inner(req);
              if (res.statusCode == 404 && !res.headers.containsKey('x-content-type-options')) {
                return _error(404, 'Not found.');
              }
              return res;
            } catch (_) {
              return _error(500, 'Internal server error.');
            }
          })
      .addHandler(router.call);

  final server = await shelf_io.serve(handler, InternetAddress.loopbackIPv4, port);
  stdout.writeln('shelf listening on http://${server.address.host}:${server.port}');
}
