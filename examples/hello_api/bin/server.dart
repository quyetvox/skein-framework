import 'dart:io';

import 'package:skein/skein.dart';

Future<void> main() async {
  final port = int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080;
  final app = SkeinApp();

  app.router.get('/', (_) => SkeinResponse.text('Hello from Skein!'));
  app.router.get(
    '/hello/:name',
    (req) => SkeinResponse.json({
      'message': 'Hello, ${req.param('name')}!',
    }),
  );

  final server = await app.start(
    address: InternetAddress.anyIPv4,
    port: port,
  );
  stdout.writeln(
      'hello_api listening on http://${server.address.host}:${server.port}');
}
