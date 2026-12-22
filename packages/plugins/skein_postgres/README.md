# `skein_postgres`

> **Loại:** `[Plugin]` — Phụ thuộc `skein` (không lồng plugin khác).

PostgreSQL **plugin** (`SkeinModule`) cho Skein: bounded connection pool, parameterized queries, explicit transactions, readiness check (`/readyz`), và graceful shutdown.

## 1. Mục đích & Phạm vi

- **Làm:** Quản lý `PostgresPool` qua `SkeinPostgresModule`, gắn health check `postgres` vào `/readyz`, đóng pool gọn gàng khi `SkeinApp.close()`, và đọc cấu hình có validation từ `EnvConfig`.
- **Không làm:** Không phải ORM nặng, không tự chạy DB migration khi khởi động API replica (`ADR-006`).

## 2. Cài đặt & Yêu cầu

```yaml
dependencies:
  skein:
    path: ../../core/skein
  skein_postgres:
    path: ../../plugins/skein_postgres
```

- Dart SDK: `^3.5.0`
- Depends only on `skein` (cung cấp `PostgresDriver` phù hợp cho môi trường chạy của bạn).

## 3. Bắt đầu nhanh (Quick Start)

```dart
import 'package:skein/skein.dart';
import 'package:skein_postgres/skein_postgres.dart';

final config = PostgresPoolConfig.fromEnv(EnvConfig.fromEnvironment());
final app = SkeinApp()
  ..use(SkeinPostgresModule(config: config, driver: myPostgresDriver))
  ..enableHealthEndpoints();
// Lấy pool qua DI: app.container.get<PostgresPool>()
```

## 4. Cấu hình & Giới hạn bảo mật

| Biến môi trường (`fromEnv`) | Mặc định | Ý nghĩa |
|---|---|---|
| `PGHOST`, `PGDATABASE`, `PGUSER`, `PGPASSWORD` | *(bắt buộc)* | Thông tin kết nối (password không bao giờ ghi log). |
| `PGPORT` | `5432` | Cổng TCP (validate `1..65535`). |
| `PG_POOL_MAX` | `10` | Số connection tối đa mỗi replica (`1..200`). |
| `PG_ACQUIRE_TIMEOUT_SECONDS` | `5` | Timeout chờ connection khi pool bận. |
| `PG_QUERY_TIMEOUT_SECONDS` | `15` | Timeout mặc định mỗi truy vấn. |
| `PGSSL` | `true` | Yêu cầu TLS/SSL mặc định. |

Công thức tính pool: `replicas * maxConnections + admin/worker < DB max_connections` (xem [postgres-pool-sizing.md](../../docs/guides/postgres-pool-sizing.md)).

## 5. Xử lý lỗi & Debug

- Luôn dùng parameterized queries thay vì nối chuỗi SQL.
- Kiểm tra `/readyz` để xem kết quả `pool.ping`.
- Khi shutdown, `SkeinPostgresModule.dispose()` đóng pool theo thứ tự ngược với thứ tự đăng ký.

## 6. Kiểm thử & Triển khai

```bash
cd packages/plugins/skein_postgres
dart analyze
dart test
```

Xem ví dụ hoàn chỉnh tại [`examples/postgres_crud`](../../examples/postgres_crud) và quyết định migration tại [ADR-006](../../docs/adr/ADR-006-migration-workflow.md).
