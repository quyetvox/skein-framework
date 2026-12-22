# skein_sse

`[Plugin]` Secure-by-default Server-Sent Events (SSE) streaming plugin for Skein (zero external runtime dependencies).

## 1. Mục đích & phạm vi

- Cung cấp `SseEvent` (chuẩn WHATWG EventSource) và `sseResponse(...)` trả `SkeinResponse.stream` với header `text/event-stream; charset=utf-8`, `Cache-Control: no-cache, no-transform`, và `X-Accel-Buffering: no`.
- Phù hợp cho streaming 1 chiều (LLM tokens, tiến trình job, thông báo realtime nhẹ hơn WebSocket).

## 2. Cài đặt

```yaml
dependencies:
  skein:
    path: ../../core/skein
  skein_sse:
    path: ../../plugins/skein_sse
```

## 3. Quick Start

```dart
app.router.get('/events', (req) {
  final stream = Stream<SseEvent>.fromIterable([
    SseEvent(event: 'status', id: '1', data: 'started'),
    SseEvent.json({'progress': 100}, event: 'done', id: '2'),
  ]);
  return sseResponse(stream, cancellationToken: req.cancellationToken);
});
```

## 4. Cấu hình & giới hạn bảo mật

- Chống frame injection: `SseEvent` từ chối CR/LF trong `event` và CR/LF/NUL trong `id`; dữ liệu nhiều dòng được tách an toàn thành nhiều dòng `data:`.
- `maxEventBytes` (mặc định `65536`): chặn event quá lớn.
- `maxEvents`: giới hạn tùy chọn số lượng event tối đa trên một stream.
- `keepAliveInterval` (mặc định `15s`): gửi `: keep-alive` comment frame để giữ kết nối qua proxy.
- Tích hợp `CancellationToken` để hủy stream ngay khi request timeout hoặc server shutdown.

## 5. Xử lý lỗi & debug

- `SseEvent` và `SseConfig` ném `ArgumentError` ngay khi tham số không hợp lệ.
- Khi event vượt `maxEventBytes`, stream phát `StateError` và đóng kết nối sạch.

## 6. Kiểm thử & triển khai

```bash
cd packages/plugins/skein_sse
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos
dart test
```
