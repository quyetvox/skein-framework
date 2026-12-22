import 'dart:io';

import 'package:full_stack_demo/app.dart';

Future<void> main() async {
  final dataDir = Directory('data');
  final app = await buildFullStackApp(dataDir: dataDir);
  final server = await app.start(port: 8080);
  stdout.writeln(
    'full_stack_demo listening on http://${server.address.address}:${server.port}',
  );
  stdout.writeln('OpenAPI docs: http://localhost:${server.port}/docs');
}
