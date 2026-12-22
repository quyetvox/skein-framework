# skein_idempotency

Plugin `[Plugin]` middleware xử lý header `Idempotency-Key` chống gửi trùng cho các request `POST`/`PUT`/`PATCH`/`DELETE`, phát hiện thay đổi payload và replay response cũ, không có external runtime dependency.

## Cài đặt

```yaml
dependencies:
  skein:
    path: ../../core/skein
  skein_idempotency:
    path: ../../plugins/skein_idempotency
```

## Sử dụng nhanh

```dart
final idempotency = SkeinIdempotencyModule();
final app = SkeinApp()
  ..use(idempotency)
  ..useMiddleware(idempotencyMiddleware(store: idempotency.store));
```

## Hành vi mặc định

- Gửi lại cùng `Idempotency-Key` + cùng payload → trả response đã lưu kèm header `x-idempotency-replayed: true`.
- Gửi lại cùng `Idempotency-Key` nhưng khác method/path/body → `409 Conflict`.
- Hai request đồng thời cùng `Idempotency-Key` → request thứ hai nhận `409 Conflict`.
- Response `5xx` hoặc exception → tự động `release` reservation để client retry an toàn.

## Adapter

Thay `InMemoryIdempotencyStore` bằng Redis/SQL cài đặt `IdempotencyStore` khi chạy đa instance.

## Kiểm thử

```bash
dart analyze --fatal-infos
dart test
```
