# skein_mongo

Plugin `[Plugin]` tích hợp MongoDB cho Skein theo kiến trúc port/adapter (`MongoDriver` / `MongoConnection` / `MongoCollection`), không có external runtime dependency.

## Cài đặt

```yaml
dependencies:
  skein:
    path: ../../core/skein
  skein_mongo:
    path: ../../plugins/skein_mongo
```

## Sử dụng nhanh

```dart
final app = SkeinApp()
  ..enableHealthEndpoints()
  ..use(SkeinMongoModule(
    config: MongoConfig(
      host: '127.0.0.1',
      database: 'app_db',
      maxLimit: 100,
    ),
    driver: myMongoDriver,
  ));

app.router.get('/users/:id', (req) async {
  final users = await req.container.get<MongoClient>().collection('users');
  final doc = await users.findOne(
    {'_id': req.param('id')},
    allowOperators: false,
    cancellationToken: req.cancellationToken,
  );
  return SkeinResponse.json({'user': doc});
});
```

## Bảo mật mặc định

- Chặn `$where`, `$function`, `$accumulator` theo mặc định (`allowUnsafeOperators: false`).
- `sanitizeUserFilter(...)` chặn toàn bộ key bắt đầu bằng `$`, key có `.` và ký tự NUL (`\0`) chống NoSQL operator injection.
- Giới hạn độ sâu lồng nhau (`maxFilterDepth`) và giới hạn số bản ghi (`maxLimit`).
- `MongoConfig.toString()` không bao giờ in `username` hoặc `password`.

## Giới hạn & Observability

- Tự động đăng ký readiness probe `mongo` vào `/readyz`.
- Tự động đóng connection trong `dispose()` khi tắt `SkeinApp`.

## Adapter

Tách rời driver thông qua `MongoDriver` / `MongoConnection` / `MongoCollection`, tương thích với adapter sản xuất (ví dụ `mongo_dart`) hoặc fake driver trong unit test.

## Kiểm thử

```bash
dart analyze --fatal-infos
dart test
```
