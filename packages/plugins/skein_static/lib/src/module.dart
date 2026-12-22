import 'package:skein/skein.dart';

import 'static_handler.dart';

/// Skein module that mounts secure static file serving on [SkeinApp].
class SkeinStaticModule extends SkeinModule {
  /// Creates a [SkeinStaticModule] with the given [config].
  SkeinStaticModule(this.config);

  /// Static files configuration.
  final StaticFilesConfig config;

  @override
  String get name => 'skein_static';

  @override
  void register(Container container) {
    container.registerSingleton<StaticFilesConfig>(config);
  }

  @override
  void boot(SkeinApp app) {
    final handler = StaticFilesHandler(config);
    app.useMiddleware(handler.middleware);
  }
}
