# `skein_hash`

> **Loại:** `[Hybrid]` — Lõi thuần (`lib/tasks.dart`) + `HashPlugin` mỏng.

Pure-Dart offload-ready SHA-256 & PBKDF2-HMAC-SHA256 hashing package (**Hybrid**: lõi thuần `lib/tasks.dart` + `HashPlugin` mỏng đăng ký `HashConfig` vào DI) theo chuẩn `ADR-014`.

## 1. Mục đích & Phạm vi

- **Làm:** Tính toán SHA-256 và PBKDF2-HMAC-SHA256 thuần Dart với versioned wire DTOs (`Sha256Job`, `Pbkdf2Job`, `DigestResult`) và giới hạn tài nguyên an toàn (`maxIterations`, `maxInputBytes`).
- **Không làm:** Không import `dart:isolate`, không gọi `Worker.run()`, không chứa HTTP route. Host app tự quyết định gọi qua `req.worker.run(...)` hoặc gọi trực tiếp.

## 2. Cài đặt & Yêu cầu

```yaml
dependencies:
  skein:
    path: ../../core/skein
  skein_hash:
    path: ../../hybrid/skein_hash
```

- Dart SDK: `>=3.5.0 <4.0.0`
- Zero external runtime dependencies.

## 3. Bắt đầu nhanh (Quick Start)

```dart
import 'package:skein/skein.dart';
import 'package:skein_hash/skein_hash.dart';

final app = SkeinApp(config: const SkeinConfig(workers: 2))
  ..use(HashPlugin(defaultIterations: 10000, maxIterations: 500000));

app.router.post('/digest', (SkeinRequest req) async {
  final bytes = await req.readBytes(maxBytes: 10 * 1024 * 1024);
  final config = app.container.get<HashConfig>();
  final wire = await req.worker.run(
    sha256DigestTask,
    Sha256Job(bytes: bytes, config: config).toWire(),
  );
  final result = DigestResult.fromWire(wire);
  return SkeinResponse.json(result.toJson());
});
```

## 4. Cấu hình & Giới hạn bảo mật

| Tham số `HashPlugin` / `HashConfig` | Mặc định | Ý nghĩa |
|---|---|---|
| `defaultIterations` | `10000` | Số vòng lặp mặc định cho `Pbkdf2Job`. |
| `maxIterations` | `500000` | Giới hạn cứng chống CPU DoS. |
| `maxInputBytes` | `32 MiB` | Giới hạn kích thước input cho SHA-256. |

> **Lưu ý production:** Với băm mật khẩu người dùng, cân nhắc đặt `defaultIterations` đủ cao theo chuẩn hiện hành (hoặc dùng Argon2id khi có native binding) và luôn kết hợp salt ngẫu nhiên duy nhất cho từng người dùng.

## 5. Xử lý lỗi & Debug

Lỗi domain được trả dưới dạng wire data (`{'v': hashWireVersion, 'error': code, 'message': msg}`) và giải mã thành sealed `HashError` khi gọi `DigestResult.fromWire(wire)`:

- `HashVersionMismatch` (`version_mismatch`): phiên bản wire DTO không khớp.
- `HashInvalidInput` (`invalid_input`): thiếu hoặc sai kiểu dữ liệu đầu vào.
- `HashLimitExceeded` (`limit_exceeded`): vượt `maxInputBytes` hoặc `maxIterations`.
- `UnknownHashError`: mã lỗi wire không xác định.

## 6. Kiểm thử & Triển khai

```bash
cd packages/hybrid/skein_hash
dart analyze
dart test
```

Xem ví dụ chạy song song `skein_hash` + `skein_image` trên cùng Core `Worker` pool tại [`examples/media_pipeline`](../../examples/media_pipeline).
