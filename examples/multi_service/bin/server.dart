import 'dart:io';

import 'package:skein/skein.dart';

class ClockService {
  DateTime nowUtc() => DateTime.now().toUtc();
}

class GreetingService {
  GreetingService(this._clock, this._prefix);

  final ClockService _clock;
  final String _prefix;

  Map<String, Object?> greet(String name) => {
        'message': '$_prefix, $name!',
        'timestamp': _clock.nowUtc().toIso8601String(),
      };
}

class CoreServicesModule extends SkeinModule {
  CoreServicesModule({required this.greetingPrefix});

  final String greetingPrefix;

  @override
  String get name => 'core_services';

  @override
  void register(Container container) {
    container.registerSingleton<ClockService>(ClockService());
    container.registerLazySingleton<GreetingService>(
      (c) => GreetingService(c.get<ClockService>(), greetingPrefix),
    );
  }
}

class GreetingApiModule extends SkeinModule {
  @override
  String get name => 'greeting_api';

  @override
  List<String> get dependsOn => const ['core_services'];

  @override
  void boot(SkeinApp app) {
    app.router.get('/greet/:name', (req) {
      final service = req.container.get<GreetingService>();
      req.context.logger.info('greeting requested', fields: {
        'name': req.param('name'),
      });
      return SkeinResponse.json(service.greet(req.param('name') ?? 'world'));
    });
  }
}

Future<void> main() async {
  final env = EnvConfig();
  final port = env.optionalInt('PORT', defaultValue: 8080, min: 1, max: 65535);
  final prefix = env.optionalString('GREETING_PREFIX', defaultValue: 'Hello')!;
  final debug = env.optionalBool('DEBUG', defaultValue: false);
  env.throwIfInvalid();

  final app = SkeinApp(
    config: SkeinConfig(
      instanceName: 'multi-service',
      debug: debug,
    ),
    logger: JsonConsoleLogger(),
  )
    ..enableHealthEndpoints()
    ..use(CoreServicesModule(greetingPrefix: prefix))
    ..use(GreetingApiModule());

  app.health.registerReadinessCheck(
    'clock',
    (_) => const HealthCheckResult.ok('available'),
  );

  final server = await app.start(address: InternetAddress.anyIPv4, port: port);
  app.listenForShutdownSignals(onShutdownComplete: () => exit(0));
  stdout.writeln(
    'multi_service listening on http://${server.address.host}:${server.port}',
  );
}
