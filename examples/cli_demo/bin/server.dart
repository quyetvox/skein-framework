import 'dart:io';

import 'package:skein/skein.dart';

import 'routes.g.dart';

Future<void> main() async {
  final port = int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080;

  final app = SkeinApp(
    config: const SkeinConfig(
      maxBodyBytes: 1024 * 1024,
      bodyReadTimeout: Duration(seconds: 15),
      requestTimeout: Duration(seconds: 30),
    ),
  );

  await app.initialize();
  registerGeneratedRoutes(app);

  app.router.get('/healthz', (req) async {
    return SkeinResponse.json(const {'status': 'ok'});
  });
  app.router.get('/readyz', (req) async {
    final report = await app.health.checkReadiness(req.cancellationToken);
    return SkeinResponse.json(
      report.toJson(),
      statusCode: report.healthy ? 200 : 503,
    );
  });

  final server = await app.start(port: port);
  app.listenForShutdownSignals();
  stdout.writeln(
    'cli_demo listening on http://127.0.0.1:${server.port}',
  );
}
