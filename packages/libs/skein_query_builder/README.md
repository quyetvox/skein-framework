# skein_query_builder

> **Loại:** `[Lib]` — Thư viện thuần Dart (zero runtime dependencies, không phụ thuộc `skein`).

Immutable, multi-dialect parameterized SQL query builder for PostgreSQL, MySQL, and SQLite.

## 1. Mục đích & Phạm vi

- **Giải quyết:** Xây câu lệnh SQL (`SELECT`, `INSERT`, `INSERT MANY`, `UPDATE`, `DELETE`, `JOIN`, subquery, nested `WHERE` groups, `COUNT(*)`) một cách tường minh, an toàn SQL injection, không reflection và không codegen.
- **Không làm:** Không chứa database driver, connection pool, global singleton, auto-migration, hay lazy-loading ORM. Việc thực thi SQL nằm ở các plugin DB (`skein_postgres`, `skein_mysql`, `skein_sqlite`).

## 2. Cài đặt & Yêu cầu

- Dart SDK: `>=3.5.0 <4.0.0`
- Runtime dependencies: **không có**

```yaml
dependencies:
  skein_query_builder:
    path: ../../packages/libs/skein_query_builder
```

## 3. Bắt đầu nhanh (Quick Start)

```dart
import 'package:skein_query_builder/skein_query_builder.dart';

void main() {
  final base = QueryBuilder.select('users', dialect: SqlDialect.postgres)
      .columns(['id', 'email'])
      .whereEq('status', 'active')
      .whereIn('role', ['admin', 'editor']);

  final page = base.orderBy('created_at', ascending: false).paginate(1, 20).build();
  final count = base.buildCount();

  // page.sql    -> SELECT "id", "email" FROM "users" WHERE "status" = @p0 AND "role" IN (@p1, @p2) ORDER BY "created_at" DESC LIMIT 20 OFFSET 0
  // page.params -> {p0: active, p1: admin, p2: editor}
  // count.sql   -> SELECT COUNT(*) AS "total" FROM "users" WHERE "status" = @p0 AND "role" IN (@p1, @p2)
  print(page);
  print(count);
}
```

## 4. Cấu hình & Giới hạn Bảo mật

| Dialect | Quote Identifier | Placeholder | Pagination |
|---|---|---|---|
| `SqlDialect.postgres` | `"ident"` | `@p0`, `@p1`, ... (`params`) | `LIMIT n OFFSET m` |
| `SqlDialect.mysql` | `` `ident` `` | `?` (`positionalParams`) | `LIMIT n OFFSET m` |
| `SqlDialect.sqlite` | `"ident"` | `?` (`positionalParams`) | `LIMIT n OFFSET m` |

- **Chống SQL Injection:** Mọi tên bảng, cột, alias và operator đều được kiểm tra strict regex / whitelist trước khi compile.
- **Xử lý `NULL` và `IN []` an toàn:**
  - `whereEq('col', null)` tự sinh `IS NULL`; `whereNotEq('col', null)` tự sinh `IS NOT NULL`.
  - `whereIn('col', [])` sinh `1 = 0` (không bao giờ âm thầm bỏ filter làm lộ dữ liệu).
  - `whereNotIn('col', [])` sinh `1 = 1`.
- **Log an toàn:** `BuiltSql.toString()` chỉ in `sql` template và số lượng params, không bao giờ in giá trị parameter (tránh rò rỉ PII/password).
- **Cảnh báo `*Raw`:** Các hàm `whereRaw`, `selectRaw`, `joinRaw`, và `rawExpressions` là escape hatch — tuyệt đối không nội suy dữ liệu chưa kiểm duyệt từ client.

## 5. Xử lý Lỗi & Debug

- Mọi lỗi đầu vào (identifier/operator không hợp lệ, `insertMany` lệch cột, `page < 1`, `perPage < 1`, `raw` dư param) đều ném `ArgumentError` ngay tại thời điểm build.
- `build()` hoàn toàn tất định (counter cục bộ, không global static state), an toàn khi tái sử dụng hoặc test song song.

## 6. Kiểm thử & Triển khai

```bash
cd packages/libs/skein_query_builder
dart pub get
dart analyze --fatal-infos
dart test
```
