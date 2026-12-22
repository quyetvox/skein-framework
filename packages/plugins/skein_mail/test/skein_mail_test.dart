import 'dart:async';

import 'package:skein/skein.dart';
import 'package:skein_mail/skein_mail.dart';
import 'package:test/test.dart';

class _SlowMailSender implements MailSender {
  @override
  Future<MailSendResult> send(
    MailMessage message, {
    CancellationToken? cancellationToken,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    return const MailSendResult(messageId: 'slow-1');
  }

  @override
  Future<void> close() async {}
}

void main() {
  group('MailMessage validation', () {
    test('rejects invalid addresses and CR/LF header injection', () {
      expect(() => MailAddress('not-an-email'), throwsArgumentError);
      expect(
          () => MailAddress('a@b.com\r\nBcc: evil@x.com'), throwsArgumentError);
      expect(
          () => MailAddress('a@b.com', name: 'Bad\nName'), throwsArgumentError);
      expect(
        () => MailAttachment(filename: 'a\nb.txt', bytes: const [1]),
        throwsArgumentError,
      );
      expect(
        () => MailMessage(
          from: MailAddress('from@example.com'),
          to: [MailAddress('to@example.com')],
          subject: 'Hello\r\nBcc: evil@x.com',
          text: 'body',
        ),
        throwsArgumentError,
      );
      expect(
        () => MailMessage(
          from: MailAddress('from@example.com'),
          to: [MailAddress('to@example.com')],
          subject: 'Valid',
          text: 'body',
          headers: const {'X-Test': 'ok\nbad'},
        ),
        throwsArgumentError,
      );
      expect(
        () => MailMessage(
          from: MailAddress('from@example.com'),
          to: [MailAddress('to@example.com')],
          subject: 'Empty body',
        ),
        throwsArgumentError,
      );
    });
  });

  group('MailService', () {
    test('enforces maxRecipients and attachment size bounds', () async {
      final service = MailService(
        sender: InMemoryMailSender(),
        config: MailConfig(
          maxRecipients: 2,
          maxAttachmentBytes: 4,
          maxTotalAttachmentBytes: 6,
        ),
      );

      final tooMany = MailMessage(
        from: MailAddress('a@example.com'),
        to: [MailAddress('1@example.com'), MailAddress('2@example.com')],
        cc: [MailAddress('3@example.com')],
        subject: 'Hi',
        text: 'body',
      );
      await expectLater(service.send(tooMany), throwsArgumentError);

      final bigFile = MailMessage(
        from: MailAddress('a@example.com'),
        to: [MailAddress('1@example.com')],
        subject: 'Hi',
        text: 'body',
        attachments: [
          MailAttachment(filename: 'big.bin', bytes: [1, 2, 3, 4, 5])
        ],
      );
      await expectLater(service.send(bigFile), throwsArgumentError);

      final tooBigTotal = MailMessage(
        from: MailAddress('a@example.com'),
        to: [MailAddress('1@example.com')],
        subject: 'Hi',
        text: 'body',
        attachments: [
          MailAttachment(filename: 'a.bin', bytes: [1, 2, 3, 4]),
          MailAttachment(filename: 'b.bin', bytes: [1, 2, 3]),
        ],
      );
      await expectLater(service.send(tooBigTotal), throwsArgumentError);
    });

    test('dispatches safely and logs metadata only (no subject/body/address)',
        () async {
      final logger = MemoryLogger();
      final sender = InMemoryMailSender();
      final service = MailService(sender: sender, logger: logger);

      final result = await service.send(
        MailMessage(
          from: MailAddress('no-reply@example.com'),
          to: [MailAddress('secret-user@example.com')],
          subject: 'OTP 987654',
          text: 'Your secret reset code is 987654',
        ),
      );

      expect(result.messageId, equals('mem-1'));
      expect(sender.sent, hasLength(1));

      final logString =
          logger.records.map((r) => '${r.message} ${r.fields}').join('\n');
      expect(logString, contains('mem-1'));
      expect(logString, isNot(contains('987654')));
      expect(logString, isNot(contains('secret-user@example.com')));
    });

    test('enforces sendTimeout', () async {
      final service = MailService(
        sender: _SlowMailSender(),
        config: MailConfig(sendTimeout: const Duration(milliseconds: 20)),
      );
      final msg = MailMessage(
        from: MailAddress('a@example.com'),
        to: [MailAddress('b@example.com')],
        subject: 'Slow',
        text: 'body',
      );
      await expectLater(service.send(msg), throwsA(isA<TimeoutException>()));
    });

    test('integrates with SkeinApp lifecycle and closes sender on dispose',
        () async {
      final sender = InMemoryMailSender();
      final module = MailModule(sender: sender);
      final app = SkeinApp()..use(module);

      await app.initialize();
      expect(app.container.get<MailService>(), same(module.service));
      expect(sender.isClosed, isFalse);

      await app.close();
      expect(sender.isClosed, isTrue);
    });
  });
}
