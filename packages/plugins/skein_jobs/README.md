# skein_jobs

`[Plugin]` Port-based durable background job runner for Skein with retries, exponential backoff + jitter, visibility timeout, idempotency keys, dead-letter queue (DLQ), and graceful shutdown.

## 1. Mục đích & phạm vi

- Khác với Core `Worker` (CPU-only trong RAM, mất khi restart), `skein_jobs` xử lý tác vụ nền bền vững qua port `JobStore` (chạy I/O async trên main isolate, không import `dart:isolate` / `Worker.run` trong plugin).
- Bao gồm `InMemoryJobStore` có giới hạn để dev/test; production nên cắm adapter PostgreSQL (`SKIP LOCKED`) hoặc Redis từ Host App.

## 2. Cài đặt

```yaml
dependencies:
  skein:
    path: ../../core/skein
  skein_jobs:
    path: ../../plugins/skein_jobs
```

## 3. Quick Start

```dart
final jobs = JobsModule(store: InMemoryJobStore());
jobs.runner.register('email.send', (job, cancelToken) async {
  final payload = job.decodePayload();
  // Gửi email...
});

final app = SkeinApp()..use(jobs);
await app.start(port: 8080);

await jobs.runner.enqueue(
  'email.send',
  {'to': 'user@example.com'},
  idempotencyKey: 'welcome-user-1',
);
```

## 4. Cấu hình & giới hạn bảo mật

- `maxPayloadBytes` (mặc định `65536`): chặn payload JSON quá lớn ngay khi `enqueue`.
- `concurrency` (mặc định `4`): giới hạn số job chạy đồng thời.
- `visibilityTimeout` (mặc định `30s`): tự động cho phép replica khác nhận lại job nếu worker chết.
- `maxAttempts` (mặc định `3`), `baseBackoff` (`1s`), `maxBackoff` (`1m`) kèm jitter chống thundering herd.
- `InMemoryJobStore` giới hạn `maxPendingJobs` và `maxDeadLetterJobs`.

## 5. Xử lý lỗi & debug

- Job chưa có handler hoặc vượt `maxAttempts` được chuyển vào Dead-Letter Queue (`moveToDeadLetter`) kèm `lastError`.
- Trong `dispose()`, `JobRunner.stop()` ngừng claim job mới và chờ job đang chạy tối đa `shutdownTimeout`.

## 6. Kiểm thử & triển khai

```bash
cd packages/plugins/skein_jobs
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos
dart test
```
