# skein_mysql

> **Loại:** `[Plugin]` — `SkeinModule` cho MySQL/MariaDB (chỉ phụ thuộc `skein`, không lồng plugin khác).

Bounded MySQL/MariaDB connection pool, positional `?` parameterized queries, explicit transactions with rollback guarantees, and readiness health checks for Skein.

## 1. Mục đích & Phạm vi

- **Giải quyết:** Quản lý connection pool giới hạn cứng, acquire timeout, `CancellationToken`, transaction rollback tự động, readiness probe (`/readyz` với check `mysql`), và graceful shutdown cho MySQL/MariaDB.
- **Không làm:** Không ép cứng một driver cụ thể (cắm `mysql_dart` hoặc test driver qua `MysqlDriver`), không chứa ORM hay global singleton.

## 2. Cài đặt & Yêu cầu

- Dart SDK: `>=3.5.0 <4.0.0`
- Dependencies: `skein` (khuyến nghị kết hợp adapter `package:mysql_dart` trong host app).

```yaml
dependencies:
  skein:
    path: ../../core/skein
  skein_mysql:
    path: ../../packages/plugins/skein_mysql
```

## 3. Bắt đầu nhanh (Quick Start)

```dart
import 'package:skein/skein.dart';
import 'package:skein_mysql/skein_mysql.dart';

void main() async {
  final app = SkeinApp();
  app.use(
    SkeinMysqlModule(
      config: MysqlPoolConfig.fromEnv(EnvConfig.fromPlatform()),
      driver: myMysqlDartDriver, // Implements MysqlDriver
    ),
  );

  app.router.get('/users/:id', (req) async {
    final pool = req.container.get<MysqlPool>();
    final res = await pool.execute(
      MysqlQuery(
        'SELECT `id`, `email` FROM `users` WHERE `id` = ?',
        parameters: [req.param('id')],
      ),
      cancellationToken: req.cancellationToken,
    );
    if (res.rows.isEmpty) {
      throw const NotFoundException('User not found.');
    }
    return SkeinResponse.json(res.rows.first);
  });

  await app.start();
}
```

Kết hợp với `skein_query_builder`:

```dart
final built = QueryBuilder.select('users', dialect: SqlDialect.mysql)
    .columns(['id', 'email'])
    .whereEq('status', 'active')
    .build();
final res = await pool.execute(
  MysqlQuery(built.sql, parameters: built.positionalParams),
);
```

## 4. Cấu hình & Giới hạn Bảo mật

| Biến môi trường | Mặc định | Ý nghĩa |
|---|---|---|
| `MYSQL_HOST` | *(bắt buộc)* | Host MySQL/MariaDB |
| `MYSQL_PORT` | `3306` | Port TCP (`1..65535`) |
| `MYSQL_DATABASE` | *(bắt buộc)* | Tên database |
| `MYSQL_USER` | *(bắt buộc)* | Username |
| `MYSQL_PASSWORD` | *(bắt buộc)* | Password (không log) |
| `MYSQL_POOL_MAX` | `10` | Số connection tối đa mỗi replica (`1..200`) |
| `MYSQL_ACQUIRE_TIMEOUT_SECONDS` | `5` | Timeout chờ connection rảnh |
| `MYSQL_QUERY_TIMEOUT_SECONDS` | `15` | Timeout mặc định mỗi query |
| `MYSQL_SSL` | `true` | Bật TLS/SSL mặc định |

## 5. Xử lý Lỗi & Debug

- `MysqlPoolExhaustedException` → HTTP `503 Service Unavailable`.
- `MysqlUniqueConstraintException` (`1062` / SQLSTATE `23000`) → HTTP `409 Conflict`.
- `OperationCancelledException` khi client ngắt kết nối lúc đang chờ connection.
- Transaction tự động `ROLLBACK` khi callback throw hoặc bị hủy.

## 6. Kiểm thử & Triển khai

```bash
cd packages/plugins/skein_mysql
dart pub get
dart analyze --fatal-infos
dart test
```

Khi chạy nhiều replica, đảm bảo: `replicas * MYSQL_POOL_MAX + admin_conns < max_connections`.
