import 'dart:collection';

import 'package:skein/skein.dart';

import 'message.dart';

/// Result returned by a [MailSender] after accepting a message.
class MailSendResult {
  /// Creates a [MailSendResult].
  const MailSendResult({
    required this.messageId,
    this.provider,
  });

  /// Provider-assigned or generated message identifier.
  final String messageId;

  /// Optional transport/provider label (for example `smtp`, `resend`, `memory`).
  final String? provider;
}

/// Transport port for sending transactional emails.
///
/// Production deployments should implement this port using an SMTP client
/// (for example `mailer`) or a provider HTTP API (Resend, Postmark, SES).
abstract interface class MailSender {
  /// Delivers [message] via the underlying transport.
  Future<MailSendResult> send(
    MailMessage message, {
    CancellationToken? cancellationToken,
  });

  /// Releases transport resources during graceful shutdown.
  Future<void> close();
}

/// Bounded in-memory [MailSender] for local development and tests.
class InMemoryMailSender implements MailSender {
  /// Creates an [InMemoryMailSender].
  InMemoryMailSender({this.maxMessages = 1000});

  /// Maximum number of sent messages retained in memory (oldest dropped first).
  final int maxMessages;

  final Queue<MailMessage> _sent = Queue<MailMessage>();
  int _seq = 0;
  bool _closed = false;

  /// Whether [close] has been called.
  bool get isClosed => _closed;

  /// Snapshot of messages captured by this sender.
  List<MailMessage> get sent => List.unmodifiable(_sent);

  @override
  Future<MailSendResult> send(
    MailMessage message, {
    CancellationToken? cancellationToken,
  }) async {
    if (_closed) {
      throw StateError('InMemoryMailSender has been closed.');
    }
    if (cancellationToken != null && cancellationToken.isCancelled) {
      throw OperationCancelledException(cancellationToken.reason!);
    }
    _seq++;
    while (_sent.length >= maxMessages) {
      _sent.removeFirst();
    }
    _sent.addLast(message);
    return MailSendResult(messageId: 'mem-$_seq', provider: 'memory');
  }

  @override
  Future<void> close() async {
    _closed = true;
  }
}
