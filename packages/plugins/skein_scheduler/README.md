# skein_scheduler

`[Plugin]` UTC-first cron and interval scheduler for Skein with overlap prevention, `SchedulerLock` port for multi-replica safety, and graceful shutdown (zero external runtime dependencies).

## 1. Mục đích & phạm vi

- Lên lịch tác vụ định kỳ theo khoảng thời gian (`addInterval`) hoặc biểu thức cron 5 trường **UTC** (`addCron`).
- Chạy async trên main isolate (không import `dart:isolate` / `Worker.run` trong plugin — tuân thủ `ADR-014`).
- Hỗ trợ port `SchedulerLock` để tránh chạy trùng khi deploy nhiều replica (hoặc dùng Kubernetes CronJob cho batch lớn).

## 2. Cài đặt

```yaml
dependencies:
  skein:
    path: ../../core/skein
  skein_scheduler:
    path: ../../plugins/skein_scheduler
```

## 3. Quick Start

```dart
final schedulerModule = SchedulerModule(
  lock: const NoopSchedulerLock(), // Production: Postgres advisory lock / Redis lock
);
schedulerModule.scheduler.addCron('cleanup.sessions', '0 * * * *', (cancelToken) async {
  // Xóa session hết hạn...
});

final app = SkeinApp()..use(schedulerModule);
await app.start(port: 8080);
```

## 4. Cấu hình & giới hạn bảo mật

- `preventOverlap: true` (mặc định): bỏ qua lần chạy mới nếu lần chạy trước chưa xong.
- Mọi tính toán `CronSchedule` luôn dùng **UTC** tường minh.
- `SchedulerLock`: truyền lock phân tán (Postgres/Redis) từ Host App khi chạy >1 replica.
- `CronSchedule.nextAfter` giới hạn tìm kiếm 4 năm để tránh vòng lặp vô hạn với ngày không tồn tại (ví dụ 31/02).

## 5. Xử lý lỗi & debug

- Biểu thức cron sai định dạng, tên job rỗng/trùng, hoặc `interval <= 0` ném `ArgumentError` ngay khi đăng ký.
- Exception trong callback được log qua `SkeinLogger`, vẫn giải phóng cờ `active` và `SchedulerLock` trong `finally`.

## 6. Kiểm thử & triển khai

```bash
cd packages/plugins/skein_scheduler
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos
dart test
```
