# skein_metrics

`[Plugin]` Lightweight Prometheus text-exposition metrics (`0.0.4`) for Skein with zero external runtime dependencies.

## 1. Mục đích & phạm vi

- Thu thập HTTP metrics qua `SkeinApp.addRequestObserver(...)`:
  - `skein_http_requests_total` (counter: `method`, `route`, `status`)
  - `skein_http_request_duration_seconds` (histogram: `method`, `route`, `le`)
  - `skein_http_in_flight` (gauge)
- Thu thập Worker metrics từ `SkeinApp.worker.metrics` (`skein_worker_*`).
- Dùng `RequestMetricsEvent.routePattern` (hoặc `'unmatched'`) để tránh cardinality explosion.

## 2. Cài đặt

```yaml
dependencies:
  skein:
    path: ../../core/skein
  skein_metrics:
    path: ../../plugins/skein_metrics
```

## 3. Quick Start

```dart
final app = SkeinApp()
  ..use(MetricsModule(
    config: MetricsConfig(
      path: '/metrics',
      maxRouteLabels: 256,
      bearerToken: Platform.environment['METRICS_TOKEN'],
    ),
  ));

app.router.get('/users/:id', (req) => SkeinResponse.json({'id': req.param('id')}));
await app.start(port: 8080);
```

## 4. Cấu hình & giới hạn bảo mật

- `maxRouteLabels` (mặc định `256`): mọi `route` mới vượt giới hạn được gộp vào `overflow` để chống cardinality DoS.
- `bearerToken`: khi cấu hình, `/metrics` yêu cầu `Authorization: Bearer <token>` và so sánh constant-time.
- Khi để `bearerToken: null`, chỉ nên expose `/metrics` trong mạng nội bộ / sau reverse proxy chặn truy cập public.
- Mọi label value được escape đúng chuẩn Prometheus (`\`, `"`, `\n`).

## 5. Xử lý lỗi & debug

- `MetricsConfig` ném `ArgumentError` ngay khi khởi tạo nếu `path` không bắt đầu bằng `/`, `maxRouteLabels <= 0`, hoặc `durationBuckets` không tăng dần dương hữu hạn.
- Khi `bearerToken` sai hoặc thiếu, endpoint trả `401 Unauthorized` dạng Problem Details kèm header `WWW-Authenticate: Bearer realm="metrics"`.

## 6. Kiểm thử & triển khai

```bash
cd packages/plugins/skein_metrics
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos
dart test
```
