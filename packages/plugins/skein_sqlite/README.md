# skein_sqlite

Plugin `[Plugin]` tích hợp SQLite cho Skein, hỗ trợ trực tiếp `skein_query_builder` (`SqlDialect.sqlite`), transaction nguyên tử, readiness probe, và kèm **adapter thật `Sqlite3CliDriver`** (dùng binary `sqlite3` hệ thống, không external pub dependency).

## Cài đặt

```yaml
dependencies:
  skein:
    path: ../../core/skein
  skein_sqlite:
    path: ../../plugins/skein_sqlite
```

## Sử dụng nhanh

```dart
final app = SkeinApp()
  ..enableHealthEndpoints()
  ..use(SkeinSqliteModule(config: SqliteConfig(path: 'data/app.db')));

final db = app.container.get<SqliteDatabase>();
final built = QueryBuilder.select('items', dialect: SqlDialect.sqlite)
  .columns(['id', 'name'])
  .where('id', '=', 1)
  .build();
final result = await db.executeBuilt(built);
```

## Bảo mật mặc định

- Truyền SQL qua `stdin` của tiến trình `sqlite3`, không lộ SQL/tham số trong argv.
- Binding `?` kiểm tra số lượng tham số, kiểu dữ liệu, từ chối NUL byte / float không hữu hạn, và escape chuỗi an toàn ngoài string literal.
- `SqliteQuery.fromBuilt` chặn sai dialect (`SqlDialect.sqlite`).

## Kiểm thử

```bash
dart analyze --fatal-infos
dart test
```
