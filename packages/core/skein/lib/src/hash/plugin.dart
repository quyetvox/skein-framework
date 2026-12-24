import '../app.dart';
import '../container.dart';
import '../module.dart';
import 'config.dart';

/// Pure Skein module that registers [HashConfig] into the app [Container].
///
/// Completely unaware of worker isolates or HTTP routes (`ADR-014`).
class HashPlugin extends SkeinModule {
  /// Creates a [HashPlugin] with optional safety limits.
  HashPlugin({
    int defaultIterations = 10000,
    int maxIterations = 500000,
    int maxInputBytes = 32 * 1024 * 1024,
  }) : config = HashConfig(
          defaultIterations: defaultIterations,
          maxIterations: maxIterations,
          maxInputBytes: maxInputBytes,
        );

  /// Configuration instance owned by this plugin.
  final HashConfig config;

  @override
  String get name => 'hash';

  @override
  void register(Container container) {
    container.registerSingleton<HashConfig>(config);
  }
}
