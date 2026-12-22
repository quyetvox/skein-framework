# skein_mail

`[Plugin]` Secure-by-default transactional email plugin for Skein with a minimal `MailSender` port, MIME header-injection guards, recipient/attachment bounds, and safe metadata-only logging.

## 1. Mục đích & phạm vi

- Cung cấp `MailAddress`, `MailAttachment`, `MailMessage`, port `MailSender`, `InMemoryMailSender` (dev/test), `MailService`, và `MailModule`.
- Zero external runtime deps — Host App cắm adapter SMTP (`mailer`) hoặc HTTP API (Resend, Postmark, SendGrid, SES) qua `MailSender`.

## 2. Cài đặt

```yaml
dependencies:
  skein:
    path: ../../core/skein
  skein_mail:
    path: ../../plugins/skein_mail
```

## 3. Quick Start

```dart
final mailModule = MailModule(
  sender: InMemoryMailSender(), // Production: SMTP / HTTP API adapter
  config: MailConfig(maxRecipients: 20),
);
final app = SkeinApp()..use(mailModule);
await app.initialize();

final result = await mailModule.service.send(
  MailMessage(
    from: MailAddress('no-reply@example.com', name: 'Skein'),
    to: [MailAddress('user@example.com')],
    subject: 'Welcome',
    text: 'Hello from Skein!',
  ),
);
```

## 4. Cấu hình & giới hạn bảo mật

- Chống MIME header injection: từ chối mọi ký tự điều khiển (`CR`, `LF`, `NUL`, `<= 0x1f`, `0x7f`) trong địa chỉ, tên hiển thị, `subject`, `filename`, `contentType`, và custom headers.
- `maxRecipients` (mặc định `50`), `maxAttachmentBytes` (`10 MiB`), `maxTotalAttachmentBytes` (`25 MiB`), `sendTimeout` (`15s`).
- `allowInsecure` mặc định `false` để nhắc adapter tắt kết nối plaintext.
- Chỉ log metadata an toàn (`messageId`, `provider`, `recipientCount`, `attachmentCount`); **không** log nội dung email, subject hay địa chỉ (tránh lộ OTP/link reset).

## 5. Xử lý lỗi & debug

- `MailAddress`, `MailAttachment`, `MailMessage`, và `MailConfig` ném `ArgumentError` ngay khi input không hợp lệ.
- Khi `send` vượt `sendTimeout`, ném `TimeoutException`.
- Trong `dispose()`, `MailModule` gọi `sender.close()`.

## 6. Kiểm thử & triển khai

```bash
cd packages/plugins/skein_mail
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos
dart test
```
