# `skein_rate_limit`

> **Loại:** `[Plugin]` — Phụ thuộc `skein` (zero external runtime deps, không lồng plugin khác).

Rate-limiting **plugin** (`RateLimiter` middleware + `RateLimitPlugin` mỏng) cho Skein: bounded fixed-window `O(1)`, mặc định chống giả mạo proxy header (`trustProxyHeaders: false`), trả lỗi chuẩn RFC 9457 `429 Too Many Requests` kèm `Retry-After` và `X-RateLimit-*`.

## 1. Mục đích & Phạm vi

- **Làm:** Giới hạn tần suất request theo client IP (hoặc `keyExtractor` tùy chọn), chạy `O(1)` trên `InMemoryRateLimitStore` có trần `maxKeys`, và cung cấp port `RateLimitStore` để Host App gắn store phân tán (vd: Redis) mà **không** lồng plugin.
- **Không làm:** Không chứa Redis/Valkey client, không tự tạo global singleton, không tự bật `trustProxyHeaders`.

## 2. Cài đặt & Yêu cầu

```yaml
dependencies:
  skein:
    path: ../../core/skein
  skein_rate_limit:
    path: ../../plugins/skein_rate_limit
```

Không có dependency bên ngoài. Yêu cầu Dart SDK `^3.5.0`.

## 3. Quick Start

```dart
import 'package:skein/skein.dart';
import 'package:skein_rate_limit/skein_rate_limit.dart';

void main() async {
  final limiter = RateLimiter(
    limit: 60,
    window: const Duration(minutes: 1),
  );

  final app = SkeinApp()..use(RateLimitPlugin(limiter));
  app.useMiddleware(limiter.middleware);
  app.router.get('/ping', (_) => SkeinResponse.text('pong'));

  await app.start(port: 8080);
}
```

Gắn Redis / shared store ở **Host App** (không lồng plugin):

```dart
class RedisRateLimitStore implements RateLimitStore {
  @override
  Future<RateLimitDecision> check({
    required String key,
    required int limit,
    required Duration window,
  }) async {
    // Gọi Redis/Valkey client do Host App quản lý.
    throw UnimplementedError();
  }

  @override
  Future<void> close() async {}
}

final limiter = RateLimiter(
  limit: 100,
  window: const Duration(minutes: 1),
  store: RedisRateLimitStore(),
);
```

## 4. Cấu hình & Giới hạn Bảo mật

| Tham số | Mặc định | Ghi chú |
|---|---|---|
| `limit` | *(bắt buộc, `>= 1`)* | Số request tối đa mỗi `window`. |
| `window` | *(bắt buộc, `> 0`)* | Độ dài fixed window. |
| `maxKeys` (`InMemoryRateLimitStore`) | `50000` | Chặn memory exhaustion khi có nhiều key lạ. |
| `trustProxyHeaders` | `false` | Chỉ bật `true` khi chạy sau reverse proxy đáng tin ghi đè `X-Forwarded-For` / `X-Real-IP`. |
| `keyPrefix` | `''` | Tách namespace giữa nhiều limiter/route dùng chung store. |

> **Giới hạn in-memory:** `InMemoryRateLimitStore` chỉ hiệu lực trong **1 process**. Khi chạy nhiều replica hoặc chịu tấn công key-flooding, hãy cắm `RateLimitStore` phân tán (Redis/Valkey) hoặc kết hợp rate limit ở API gateway / reverse proxy.

## 5. Lỗi & Debug

- Vượt giới hạn trả về `429 Too Many Requests` (`application/problem+json`) kèm header:
  - `X-RateLimit-Limit`
  - `X-RateLimit-Remaining`
  - `X-RateLimit-Reset` (Unix seconds)
  - `Retry-After` (số giây tối thiểu `1`)
- Tham số cấu hình sai (`limit < 1`, `window <= 0`, `maxKeys < 1`) ném `ArgumentError` ngay khi khởi tạo (fail-fast).
- Dùng `Clock` giả lập để debug/test window reset mà không cần `sleep`.

## 6. Test & Deploy

```bash
cd packages/plugins/skein_rate_limit
dart pub get
dart analyze
dart test
```

Khi tắt server (`app.close()`), `RateLimitPlugin.dispose()` tự động gọi `store.close()` để giải phóng bộ nhớ/kết nối.
