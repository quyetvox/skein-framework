# 01. Đánh giá ý tưởng framework backend bằng Dart

## Bối cảnh

Tác giả làm việc nhiều với Dart, thấy cú pháp dễ hiểu hơn Go, được biên dịch trước khi chạy (bắt lỗi cú pháp trước khi deploy), project và build nhẹ hơn Rust. Từ đó quyết định xây framework backend bằng Dart.

## Kết luận

Khả thi về kỹ thuật, nhưng **các lý do ban đầu chưa đủ mạnh** để thuyết phục người dùng khác. Phù hợp để học tập và dùng nội bộ cho team Flutter; rủi ro cao nếu nhắm cạnh tranh trực tiếp với Go, Rust, PHP.

## Điểm đúng

- **Cú pháp dễ đọc**: null safety, strong typing, async/await tự nhiên.
- **Biên dịch AOT** (`dart compile exe`): ra một binary, khởi động nhanh, không cần cài runtime.
- **Chia sẻ code với Flutter**: model, validation, DTO dùng chung client và server.
- **Build nhẹ hơn Rust**: vài giây so với vài phút; binary khoảng 5-10 MB.

## Điểm cần xem lại

1. **"Compile nên không lỗi khi deploy"**: PHP cũng có static analysis (PHPStan, Psalm). Lợi thế thật của Dart là *type safety*. Lỗi runtime (null từ DB, JSON sai định dạng, exception chưa bắt) vẫn xảy ra.
2. **Hiệu năng**: Dart AOT thường nhanh hơn PHP/Node, nhưng chậm hơn Go và Rust. Hạn chế lớn là **mô hình Isolate**: heap riêng, không chia sẻ bộ nhớ, nên cache và state dùng chung khó làm.
3. **Bộ nhớ**: có GC nên RAM cao hơn Rust/Go. Kích thước khi deploy (một binary) không khác biệt nhiều so với Go.
4. **Đã có sẵn đối thủ**: dart_frog, Shelf, Serverpod, Relic. Phải trả lời được "khác gì".

## Rủi ro hệ sinh thái

- Driver DB: PostgreSQL/MySQL có nhưng ít bảo trì; Redis, Kafka, MongoDB ít hơn.
- ORM và migration chưa trưởng thành.
- Auth/OAuth, queue, mailer, storage, OpenTelemetry còn thiếu.
- Cộng đồng nhỏ, ít tài liệu, khó tuyển người.
- Google tập trung vào Flutter; rủi ro roadmap server-side là có thật.

## Phù hợp theo mục tiêu

| Mục tiêu | Đánh giá |
|---|---|
| Học tập, thử thách bản thân | Rất đáng làm |
| Dự án cá nhân/team Flutter | Hợp lý; cân nhắc Serverpod/Relic trước |
| Sản phẩm cho cộng đồng | Rủi ro cao, cần khác biệt rõ |
| Production cần hiệu năng cao | Go/Rust phù hợp hơn |

## Bước đầu đề xuất

Thử dart_frog/Relic để hiểu giới hạn, viết prototype nhỏ (router, middleware, DI) và benchmark bằng `wrk` hoặc `oha`.
