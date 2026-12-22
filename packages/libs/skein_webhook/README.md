# skein_webhook

`[Lib]` Pure-Dart HMAC-SHA256 webhook signing and verification library with zero external dependencies (does not depend on `skein`).

## 1. Mục đích & phạm vi

- Ký và xác minh chữ ký webhook theo 2 định dạng phổ biến:
  - Timestamped header (`t=<unix>,v1=<hex>`, kiểu Stripe/SePay/custom) chống replay attack.
  - Raw HMAC header (`sha256=<hex>`, kiểu GitHub `X-Hub-Signature-256`).
- Hỗ trợ nhiều giá trị `v1=` trong cùng một header để xoay secret (secret rotation) không downtime.

## 2. Cài đặt

```yaml
dependencies:
  skein_webhook:
    path: ../../libs/skein_webhook
```

## 3. Quick Start

```dart
final payload = utf8.encode('{"event":"payment.succeeded"}');
final sig = WebhookSigner.signBytes(payload, secret: 'whsec_test');
final header = sig.toHeaderValue(); // t=...,v1=...

final ok = WebhookSigner.verifyHeader(
  payload,
  headerValue: header,
  secret: 'whsec_test',
  tolerance: const Duration(minutes: 5),
);
```

## 4. Cấu hình & giới hạn bảo mật

- Luôn so sánh chữ ký bằng `constantTimeEquals` (chống timing attack).
- `tolerance` mặc định `5 phút` (từ chối cả timestamp quá cũ lẫn quá xa trong tương lai).
- Từ chối header có nhiều giá trị `t=` trùng lặp (mơ hồ).
- **Quan trọng:** luôn truyền **raw request body bytes** (không re-encode JSON) khi xác minh webhook.

## 5. Xử lý lỗi & debug

- `WebhookSigner.signBytes` / `signString` ném `ArgumentError` nếu `secret` rỗng.
- `WebhookSigner.verifyHeader` ném `ArgumentError` nếu `tolerance` âm; mọi trường hợp sai chữ ký / header lỗi / hết hạn đều trả `false` an toàn.

## 6. Kiểm thử & triển khai

```bash
cd packages/libs/skein_webhook
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos
dart test
```
