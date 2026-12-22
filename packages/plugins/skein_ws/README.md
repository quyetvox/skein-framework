# skein_ws

`[Plugin]` Secure-by-default WebSocket plugin for Skein using `dart:io` `WebSocketTransformer` and `SkeinResponse.upgraded()` (zero external runtime dependencies).

## 1. Mục đích & phạm vi

- Nâng cấp kết nối HTTP sang WebSocket ngay trên `Router` của `SkeinApp` qua `SkeinResponse.upgraded()`.
- Bảo vệ mặc định trước CSWSH (`allowedOrigins`), flood kết nối (`maxConnections`, `maxConnectionsPerIp`), payload quá lớn (`maxMessageBytes`), và treo socket (`pingInterval`, `idleTimeout`).
- Graceful shutdown: đóng toàn bộ kết nối với mã `1001 Going Away` khi `app.close()`.

## 2. Cài đặt

```yaml
dependencies:
  skein:
    path: ../../core/skein
  skein_ws:
    path: ../../plugins/skein_ws
```

## 3. Quick Start

```dart
final wsModule = WebSocketModule(
  config: WebSocketConfig(
    maxConnections: 1024,
    maxConnectionsPerIp: 32,
    maxMessageBytes: 64 * 1024,
    allowedOrigins: {'https://app.example.com'},
  ),
);

final app = SkeinApp()..use(wsModule);
app.router.get(
  '/ws',
  wsModule.upgrade((conn) {
    conn.onMessage((msg) => conn.sendText('echo:$msg'));
  }),
);
await app.start(port: 8080);
```

## 4. Cấu hình & giới hạn bảo mật

- `maxConnections` (mặc định `1024`): từ chối với `503 Service Unavailable` khi đầy.
- `maxConnectionsPerIp` (mặc định `64`): từ chối với `429 Too Many Requests` khi vượt ngưỡng trên một IP.
- `maxMessageBytes` (mặc định `65536`): đóng kết nối với mã `1009 messageTooBig` nếu message lớn hơn giới hạn.
- `allowedOrigins`: khi cấu hình, kiểm tra chính xác header `Origin` (case-insensitive) và trả `403 Forbidden` nếu thiếu hoặc không khớp.
- `pingInterval` (`30s`) & `idleTimeout` (`2m`): tự động phát hiện peer chết hoặc không hoạt động.
- Đặt slot IP trước khi `await WebSocketTransformer.upgrade` để tránh TOCTOU over-admission.

## 5. Xử lý lỗi & debug

- `WebSocketConfig` ném `ArgumentError` ngay khi giá trị không hợp lệ.
- Request không phải upgrade nhận `400 Bad Request`.
- Lỗi trong `onConnect` được log qua `req.context.logger` và đóng socket với mã `1011 internalServerError`.
- Lỗi trong `onMessage` được log và không làm sập process.

## 6. Kiểm thử & triển khai

```bash
cd packages/plugins/skein_ws
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos
dart test
```
