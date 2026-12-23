import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:skein/skein.dart';
import 'package:skein_hash/skein_hash.dart';

const int _maxBodyBytes = 1024 * 1024;
const int _defaultIterations = 20000;
const int _maxIterations = 200000;

Future<void> main() async {
  final port = int.tryParse(Platform.environment['PORT'] ?? '8080') ?? 8080;
  final hashBackend = Platform.environment['SKEIN_HASH_BACKEND'] ?? 'auto';
  final hashLibPath = Platform.environment['SKEIN_HASH_NATIVE_LIB'];

  final nativeHash = hashBackend == 'dart'
      ? null
      : NativeHashBindings.tryLoad(libraryPath: hashLibPath);
  if (hashBackend == 'native' && nativeHash == null) {
    stderr.writeln(
      'FATAL: SKEIN_HASH_BACKEND=native requested but failed to load '
      '${hashLibPath ?? NativeHashBindings.libraryFileName}',
    );
    exit(1);
  }

  final app = SkeinApp(
    config: const SkeinConfig(
      maxBodyBytes: _maxBodyBytes,
      bodyReadTimeout: Duration(seconds: 15),
      requestTimeout: Duration(seconds: 30),
    ),
  );

  app.router.get('/healthz', (_) => SkeinResponse.json(const {'ok': true}));

  app.router.get('/v1/items/:id', (req) {
    final id = (req.param('id') ?? '').trim();
    if (id.isEmpty) {
      throw const BadRequestException('Invalid item id.');
    }
    final verbose = req.query['verbose'] == 'true';
    if (verbose) {
      return SkeinResponse.json({
        'id': id,
        'name': 'item-$id',
        'priceCents': 1999,
        'inStock': true,
        'tags': const ['backend', 'benchmark', 'dart'],
      });
    }
    return SkeinResponse.json({
      'id': id,
      'name': 'item-$id',
    });
  });

  app.router.post('/v1/orders', (req) async {
    final body = await req.readJson();
    if (body is! Map<String, Object?>) {
      throw const BadRequestException('Expected JSON object.');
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
      throw ValidationException(errors);
    }

    final qty = quantity as int;
    return SkeinResponse.json(
      {
        'orderId': 'ord-$customerId-$sku',
        'customerId': customerId,
        'sku': sku,
        'quantity': qty,
        'totalCents': qty * 1999,
        'status': 'created',
      },
      statusCode: HttpStatus.created,
    );
  });

  app.router.post('/v1/hash', (req) async {
    final body = await req.readJson();
    if (body is! Map<String, Object?>) {
      throw const BadRequestException('Expected JSON object.');
    }
    final password = (body['password'] as String?) ?? '';
    final salt = (body['salt'] as String?) ?? '';
    final iterations = body['iterations'] is int
        ? body['iterations'] as int
        : _defaultIterations;

    if (password.isEmpty || salt.isEmpty) {
      throw const BadRequestException('password and salt are required.');
    }
    if (iterations < 1 || iterations > _maxIterations) {
      throw const BadRequestException('iterations out of range.');
    }

    final runtime = app.nativeRuntime;
    if (runtime != null &&
        runtime.isInitialized &&
        nativeHash != null &&
        nativeHash.supportsAsync) {
      final derived = await nativeHash.pbkdf2Sha256Async(
        runtime: runtime,
        password: Uint8List.fromList(utf8.encode(password)),
        salt: Uint8List.fromList(utf8.encode(salt)),
        iterations: iterations,
      );
      return SkeinResponse.json({
        'algorithm': 'pbkdf2-sha256',
        'hex': bytesToHex(derived),
        'iterations': iterations,
      });
    }

    final result = pbkdf2HashTask(<String, Object?>{
      'v': hashWireVersion,
      'password': password,
      'salt': salt,
      'iterations': iterations,
      'maxIterations': _maxIterations,
      'backend': hashBackend,
      if (hashLibPath != null && hashLibPath.isNotEmpty)
        'libraryPath': hashLibPath,
    });
    if (result.containsKey('error')) {
      throw BadRequestException(result['message'] as String? ?? 'Hash failed.');
    }
    return SkeinResponse.json({
      'algorithm': result['algorithm'],
      'hex': result['hex'],
      'iterations': result['iterations'],
    });
  });

  final server = await app.start(address: InternetAddress.loopbackIPv4, port: port);
  final asyncMode = app.nativeRuntime != null &&
      app.nativeRuntime!.isInitialized &&
      nativeHash != null &&
      nativeHash.supportsAsync;
  final rtThreads = app.nativeRuntime?.isInitialized == true
      ? app.nativeRuntime!.threadCount
      : 0;
  stdout.writeln(
    'skein listening on http://${server.address.host}:${server.port} '
    '(hashBackend=$hashBackend, asyncRuntime=$asyncMode, nativeThreads=$rtThreads)',
  );
}
