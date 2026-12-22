# `skein_testing`

> **Loại:** `[Test]` — Chỉ dùng trong `dev_dependencies`.

Test helper package cho ứng dụng Skein: khởi chạy `SkeinApp` trên ephemeral loopback port (`0`) và cung cấp HTTP client gọn nhẹ cho integration test.

## 1. Mục đích & Phạm vi

- **Làm:** Khởi động/dừng `SkeinApp` cách ly cho mỗi test, gửi HTTP request (`get`, `post`, `put`, `patch`, `delete`, `send`), và đọc response (`statusCode`, `headers`, `body`, `bodyBytes`, `json()`, `jsonMap()`).
- **Không làm:** Không phải framework test thay thế `package:test`; chỉ dùng trong `dev_dependencies`.

## 2. Cài đặt & Yêu cầu

```yaml
dev_dependencies:
  skein_testing:
    path: ../../testing/skein_testing
  test: ^1.25.0
```

- Dart SDK: `^3.5.0`
- Depends only on `skein`.

## 3. Bắt đầu nhanh (Quick Start)

```dart
import 'package:skein/skein.dart';
import 'package:skein_testing/skein_testing.dart';
import 'package:test/test.dart';

void main() {
  test('POST /echo returns JSON body', () async {
    final app = SkeinApp();
    app.router.post('/echo', (req) async {
      final data = await req.readJson();
      return SkeinResponse.json(data);
    });

    final client = await SkeinTestClient.start(app);
    try {
      final res = await client.post('/echo', jsonBody: {'hello': 'skein'});
      expect(res.statusCode, 200);
      expect(res.jsonMap()['hello'], 'skein');
    } finally {
      await client.close();
    }
  });
}
```

> **Lưu ý tránh nhầm tên API:** Dùng `client.post(path, jsonBody: ...)` (không có `postJson()` hay tham số `json:`). Phía server dùng `req.readBytes()`, `req.readText()`, `req.readJson()`.

## 4. Cấu hình & Giới hạn bảo mật

- Tự bind cổng `0` (ephemeral port) trên loopback để chạy song song nhiều test mà không đụng cổng.
- Để test cô lập instance (`ADR-003`), khởi tạo 2 `SkeinApp` + 2 `SkeinTestClient` riêng trong cùng một process.

## 5. Xử lý lỗi & Debug

- Luôn gọi `await client.close()` trong `finally` (hoặc `addTearDown`) để không treo tiến trình test vì socket hoặc worker isolate còn mở.
- `res.body` decode UTF-8 với `allowMalformed: true` để tránh crash khi kiểm tra payload lỗi nhị phân.

## 6. Kiểm thử & Triển khai

```bash
cd packages/testing/skein_testing
dart analyze
dart test
```
