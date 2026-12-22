import 'dart:async';

import 'package:skein/skein.dart';

import 'config.dart';
import 'message.dart';
import 'sender.dart';

/// Application service wrapping a [MailSender] with recipient/attachment bounds,
/// hard timeouts, cooperative cancellation, and safe metadata-only logging.
class MailService {
  /// Creates a [MailService].
  MailService({
    required this.sender,
    MailConfig? config,
    SkeinLogger? logger,
  })  : config = config ?? MailConfig(),
        _logger = logger ?? const NoopLogger();

  /// Underlying email transport port.
  final MailSender sender;

  /// Active limits and security settings.
  final MailConfig config;

  final SkeinLogger _logger;

  /// Validates [message] against [config] and sends it via [sender].
  ///
  /// Intentionally logs only non-sensitive metadata (`messageId`, `provider`,
  /// `recipientCount`, `attachmentCount`) — never addresses, subject, or body
  /// content (which may contain OTPs or password-reset links).
  Future<MailSendResult> send(
    MailMessage message, {
    CancellationToken? cancellationToken,
  }) async {
    if (message.recipientCount > config.maxRecipients) {
      throw ArgumentError.value(
        message.recipientCount,
        'message.recipientCount',
        'Recipient count (${message.recipientCount}) exceeds maxRecipients (${config.maxRecipients}).',
      );
    }

    var totalBytes = 0;
    for (final attachment in message.attachments) {
      if (attachment.bytes.length > config.maxAttachmentBytes) {
        throw ArgumentError.value(
          attachment.bytes.length,
          'attachment.bytes',
          'Attachment "${attachment.filename}" exceeds maxAttachmentBytes (${config.maxAttachmentBytes}).',
        );
      }
      totalBytes += attachment.bytes.length;
    }
    if (totalBytes > config.maxTotalAttachmentBytes) {
      throw ArgumentError.value(
        totalBytes,
        'message.totalAttachmentBytes',
        'Total attachment bytes ($totalBytes) exceeds maxTotalAttachmentBytes (${config.maxTotalAttachmentBytes}).',
      );
    }

    if (cancellationToken != null && cancellationToken.isCancelled) {
      throw OperationCancelledException(cancellationToken.reason!);
    }

    final result = await sender
        .send(message, cancellationToken: cancellationToken)
        .timeout(config.sendTimeout);

    _logger.log(
      LogRecord(
        level: LogLevel.info,
        message: 'Email dispatched.',
        fields: {
          'messageId': result.messageId,
          if (result.provider != null) 'provider': result.provider,
          'recipientCount': message.recipientCount,
          'attachmentCount': message.attachments.length,
        },
      ),
    );

    return result;
  }

  /// Closes the underlying [sender] during graceful shutdown.
  Future<void> close() => sender.close();
}
