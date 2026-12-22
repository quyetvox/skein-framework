# skein_cache

Plugin `[Plugin]` cung cấp abstraction cache (`CacheStore`) theo kiến trúc port/adapter kèm `InMemoryCacheStore` (LRU + TTL + chống cache stampede bằng singleflight), không có external runtime dependency.

## Cài đặt

```yaml
dependencies:
  skein:
    path: ../../core/skein
  skein_cache:
    path: ../../plugins/skein_cache
```

## Sử dụng nhanh

```dart
final app = SkeinApp()..use(SkeinCacheModule());

app.router.get('/profile/:id', (req) async {
  final cache = req.container.get<CacheStore>();
  final data = await cache.getOrSet(
    'profile:${req.param('id')}',
    () async => {'id': req.param('id')},
    ttl: const Duration(minutes: 2),
  );
  return SkeinResponse.json(data);
});
```

## Bảo mật & Giới hạn mặc định

- `InMemoryCacheStore` giới hạn cứng `maxEntries` (mặc định `10000`), tự động đuổi entry hết hạn trước rồi đến LRU.
- `getOrSet` gộp các request miss đồng thời cùng key (singleflight) và không cache khi `loader` ném exception.
- Từ chối key rỗng hoặc chứa ký tự NUL (`\0`).

## Adapter

Thay `InMemoryCacheStore` bằng driver sản xuất (Redis/Valkey/Memcached) cài đặt `CacheStore`.

## Kiểm thử

```bash
dart analyze --fatal-infos
dart test
```
