# `skein_image`

> **Loại:** `[Hybrid]` — Lõi thuần (`lib/tasks.dart`) + `ImagePlugin` mỏng.

Rust-backed SIMD image processing package (**Hybrid**: lõi thuần `lib/tasks.dart` + `ImagePlugin` mỏng đăng ký `ImageConfig` và resolve `nativeDir`) có pure-Dart fallback, tuân thủ `ADR-014`.

## 1. Mục đích & Phạm vi

- **Làm:** Inspect header và resize/chuyển đổi ảnh (JPEG, PNG, lossy WebP) với kiểm tra `maxPixels` trước khi decode đầy đủ, kiểm magic bytes và strip EXIF/metadata mặc định.
- **Không làm:** Không import `dart:isolate`, không gọi `Worker.run()`, không chứa HTTP route hay logic upload multipart. Host app quyết định offload qua `req.worker.run(...)`.

## 2. Cài đặt & Yêu cầu

```yaml
dependencies:
  skein:
    path: ../../core/skein
  skein_image:
    path: ../../hybrid/skein_image
```

- Dart SDK: `>=3.5.0 <4.0.0`
- Prebuilt Rust binary (khuyến nghị đặt dưới `native/<platform>/` — xem [worker-offload-and-rust-plugins.md](../../docs/guides/worker-offload-and-rust-plugins.md)) hoặc dùng `ImageBackend.dart` fallback (PNG).

## 3. Bắt đầu nhanh (Quick Start)

```dart
import 'package:skein/skein.dart';
import 'package:skein_image/skein_image.dart';
import 'package:skein_image/tasks.dart';

final app = SkeinApp(
  config: const SkeinConfig(
    workers: 2,
    nativeDir: 'native',
  ),
)..use(ImagePlugin(backend: ImageBackend.auto));
// Trong boot(), ImagePlugin tự resolve libraryPath từ app.config.nativeDir.
// Gọi task thuần qua Core Worker:
// final out = await req.worker.run(resizeTask, ResizeJob(...).toWire());
```

## 4. Cấu hình & Giới hạn bảo mật

| Tham số `ImagePlugin` / `ImageConfig` | Mặc định | Ý nghĩa |
|---|---|---|
| `maxPixels` | `40_000_000` | Kiểm tra từ header trước khi decode toàn bộ ảnh (chống decompression bomb). |
| `maxTargetWidth` / `maxTargetHeight` | `4096` / `4096` | Giới hạn kích thước ảnh đầu ra. |
| `formats` | `{jpeg, png, webp}` | Whitelist định dạng (kiểm tra bằng magic bytes, không tin header client). |
| `stripMetadata` | `true` | Xóa EXIF/XMP/IPTC khỏi ảnh đầu ra. |
| `backend` | `ImageBackend.auto` | `auto` (ưu tiên native Rust, fallback Dart), `native`, hoặc `dart`. |
| `libraryPath` | `null` | Ghi đè đường dẫn binary; nếu `null`, `boot()` tự tra `app.config.nativeDir`. |

## 5. Xử lý lỗi & Debug

- `resizeTask` / `inspectTask` trả lỗi domain dưới dạng wire map (`{'v': imageWireVersion, 'error': code, 'message': msg}`) thay vì phụ thuộc HTTP hay `Worker*`.
- Nếu `backend: ImageBackend.native` không tìm thấy thư viện, kiểm tra tên platform và `native/<platform>/libskein_image.{dylib,so,dll}` hoặc biến môi trường `SKEIN_IMAGE_LIB_PATH`.
- Nếu kiến trúc trả `'unknown'`, truyền rõ `nativeDir` trong `SkeinConfig`.

## 6. Kiểm thử & Triển khai

```bash
cd packages/hybrid/skein_image
dart analyze
dart test
```

Production Docker chỉ cần copy thư mục `native/<platform>/` đã build sẵn (không cần cài `rustup`/`cargo`). Xem ví dụ tại [`examples/image_resize`](../../examples/image_resize) và [`examples/media_pipeline`](../../examples/media_pipeline).
