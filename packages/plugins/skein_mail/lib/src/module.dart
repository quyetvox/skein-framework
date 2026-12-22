import 'package:skein/skein.dart';

import 'config.dart';
import 'sender.dart';
import 'service.dart';

/// [SkeinModule] that registers a per-application [MailService] and closes the
/// underlying [MailSender] on `SkeinApp.close()`.
class MailModule extends SkeinModule {
  /// Creates a [MailModule].
  ///
  /// Defaults to [InMemoryMailSender] for local development and tests; inject
  /// a real SMTP or HTTP API [MailSender] adapter in production.
  MailModule({
    MailSender? sender,
    MailConfig? config,
    SkeinLogger? logger,
  }) : service = MailService(
          sender: sender ?? InMemoryMailSender(),
          config: config,
          logger: logger,
        );

  /// Per-application mail service owned by this module.
  final MailService service;

  @override
  String get name => 'skein_mail';

  @override
  void register(Container container) {
    container.registerSingleton<MailService>(service);
  }

  @override
  Future<void> dispose() => service.close();
}
