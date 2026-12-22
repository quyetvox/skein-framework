/// Security and resource bounds for [MailService].
class MailConfig {
  /// Creates a [MailConfig] with conservative production defaults.
  MailConfig({
    this.maxRecipients = 50,
    this.maxAttachmentBytes = 10 * 1024 * 1024,
    this.maxTotalAttachmentBytes = 25 * 1024 * 1024,
    this.sendTimeout = const Duration(seconds: 15),
    this.allowInsecure = false,
  }) {
    if (maxRecipients <= 0) {
      throw ArgumentError.value(
        maxRecipients,
        'maxRecipients',
        'Must be greater than 0.',
      );
    }
    if (maxAttachmentBytes <= 0) {
      throw ArgumentError.value(
        maxAttachmentBytes,
        'maxAttachmentBytes',
        'Must be greater than 0.',
      );
    }
    if (maxTotalAttachmentBytes < maxAttachmentBytes) {
      throw ArgumentError.value(
        maxTotalAttachmentBytes,
        'maxTotalAttachmentBytes',
        'Must be >= maxAttachmentBytes.',
      );
    }
    if (sendTimeout <= Duration.zero) {
      throw ArgumentError.value(
        sendTimeout,
        'sendTimeout',
        'Must be positive.',
      );
    }
  }

  /// Maximum combined count of `to`, `cc`, and `bcc` recipients per message.
  final int maxRecipients;

  /// Maximum allowed byte size for any single attachment.
  final int maxAttachmentBytes;

  /// Maximum combined attachment byte size per message.
  final int maxTotalAttachmentBytes;

  /// Hard timeout applied to each [MailSender.send] invocation.
  final Duration sendTimeout;

  /// Whether insecure (non-TLS) transports are explicitly permitted.
  ///
  /// Defaults to `false`. Adapters should refuse plaintext SMTP/HTTP when
  /// `false` unless connecting to a local development relay.
  final bool allowInsecure;
}
