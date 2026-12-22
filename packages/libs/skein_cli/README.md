# skein_cli

> **Loại:** `[Lib]` — CLI tool thuần Dart (zero runtime dependencies, không phụ thuộc `skein`)

Command-line interface cho các dự án **Skein**, lấy cảm hứng từ trải nghiệm của `dart_frog_cli` nhưng giữ nguyên triết lý **zero reflection, AOT-safe, zero runtime dependencies** của Skein.

## 1. Mục đích

- **File-based routing không reflection**: quét thư mục `routes/` và sinh `bin/routes.g.dart` tất định, an toàn cho `dart compile exe`.
- **Phát hiện xung đột sớm**: chặn trùng route (`users.dart` vs `users/index.dart`) và đụng độ dynamic segment (`/users/:id` vs `/users/:userId`).
- **Scaffolding nhanh**: tạo dự án mới (`create`), route mới (`new route`), middleware mới (`new middleware`).
- **Vòng lặp phát triển**: `skein dev` tự động regenerate routes và restart server khi file `.dart` thay đổi.
- **Chuẩn bị production**: `skein build --compile` kiểm tra `routes.g.dart`, đảm bảo có `Dockerfile`, và biên dịch binary AOT.

## 2. Cài đặt

Kích hoạt global từ đường dẫn cục bộ trong monorepo:

```bash
dart pub global activate --source path packages/libs/skein_cli
```

Hoặc chạy trực tiếp không cần cài global:

```bash
dart run packages/libs/skein_cli/bin/skein.dart --help
```

## 3. Quick Start

```bash
# Tạo dự án mới
skein create my_api
cd my_api
dart pub get

# Tạo route và middleware theo cấu trúc thư mục
skein new middleware orders
skein new route orders/[id] --methods get,patch,delete

# Xem bảng route & kiểm tra file generated
skein list
skein generate
skein generate --check

# Chạy dev server có file watch
skein dev --port 8080

# Build binary AOT cho production
skein build --compile
```

## 4. Quy ước & Bảo mật / Giới hạn

- `routes/index.dart` → `/`
- `routes/users/index.dart` → `/users`
- `routes/users/[id].dart` → `/users/:id`
- `routes/[userId]/profile.dart` → `/:userId/profile`
- Hỗ trợ named path parameters (vd: `Future<SkeinResponse> get(SkeinRequest req, {required String id})`); `skein generate` tự bind `id: req.params['id']!` và báo lỗi nếu khai báo sai tên param. Vẫn tương thích ngược với `Future<SkeinResponse> get(SkeinRequest req)`.
- `routes/_middleware.dart` → áp dụng từ thư mục hiện tại xuống mọi thư mục con (ngoài → trong).
- File bắt đầu bằng `_` (khác `_middleware.dart`) được bỏ qua như file helper.
- Static route luôn được đăng ký trước dynamic `:param` route (vd: `/users/me` luôn khớp trước `/users/:id`).
- Chặn path traversal (`..`), tên package không hợp lệ, và không ghi đè file đã tồn tại khi scaffold.
- `skein dev` restart process thay vì VM hot reload (đơn giản, không phụ thuộc `vm_service`).

Xem hướng dẫn chi tiết đầy đủ tại [`docs/guides/skein-cli.md`](../../../docs/guides/skein-cli.md).

## 5. Lỗi thường gặp & Debug

- **`routes/ directory not found`**: kiểm tra đang đứng ở root dự án hoặc truyền `--dir <path>`.
- **`Duplicate/conflicting route detected`**: hai file cùng khai báo một HTTP method và cùng cấu trúc path (vd: `/users/:id` và `/users/:userId`).
- **`bin/routes.g.dart is out of date`**: chạy `skein generate` trước khi commit hoặc gắn `skein generate --check` vào CI.

## 6. Kiểm thử & CI

```bash
cd packages/libs/skein_cli
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos
dart test
```
