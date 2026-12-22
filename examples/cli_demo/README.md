# cli_demo

Example project được **khởi tạo và quản lý hoàn toàn bằng `skein_cli`** (`create`, `new middleware`, `new route`, `generate`, `list`, `dev`, `build`), kèm bộ test kiểm chứng cả HTTP routing lẫn toàn bộ lệnh CLI.

## Cấu trúc routes

```text
routes/
├── _middleware.dart        # Root middleware: gắn header x-request-id
├── index.dart              # GET /
└── users/
    ├── _middleware.dart    # Group middleware: gắn header x-route-group: users
    ├── index.dart          # GET /users, POST /users
    ├── me.dart             # GET /users/me (static — ưu tiên trước /users/:id)
    └── [id].dart           # GET, PATCH, DELETE /users/:id
```

## Chạy thử toàn bộ lệnh CLI

Từ thư mục gốc monorepo (hoặc sau khi `dart pub global activate --source path packages/libs/skein_cli`):

```bash
# Xem trợ giúp và phiên bản
dart run packages/libs/skein_cli/bin/skein.dart --help
dart run packages/libs/skein_cli/bin/skein.dart --version

# Liệt kê bảng route đã phát hiện
dart run packages/libs/skein_cli/bin/skein.dart list --dir examples/cli_demo

# Sinh / kiểm tra bin/routes.g.dart
dart run packages/libs/skein_cli/bin/skein.dart generate --dir examples/cli_demo
dart run packages/libs/skein_cli/bin/skein.dart generate --check --dir examples/cli_demo

# Chạy dev server (watch routes/, lib/, bin/)
dart run packages/libs/skein_cli/bin/skein.dart dev --dir examples/cli_demo --port 8080

# Build chuẩn bị production hoặc compile AOT binary
dart run packages/libs/skein_cli/bin/skein.dart build --dir examples/cli_demo
dart run packages/libs/skein_cli/bin/skein.dart build --dir examples/cli_demo --compile
```

## Chạy kiểm thử

```bash
cd examples/cli_demo
dart pub get
dart analyze --fatal-infos
dart test
```
