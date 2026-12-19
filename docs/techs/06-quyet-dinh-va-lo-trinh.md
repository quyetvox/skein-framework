# 06. Quyết định và lộ trình

Tổng hợp từ các tài liệu 01-05. Tên dự án: **Skein** ([07](07-ten-du-an.md)).

## Định vị

> Framework backend Dart nhỏ, đọc hết được, không magic, an toàn theo mặc định, modular. Mở rộng bằng package tùy chọn (OpenAPI/client codegen, multi-isolate, native FFI).

Không định vị là "thay thế Go/Rust" hay "nhanh như Rust".

## Quyết định thiết kế (đề xuất, cần xác nhận)

| # | Quyết định | Lý do | Tham chiếu |
|---|---|---|---|
| D1 | Core thuần Dart, nhỏ (khoảng 3-5k dòng) | Giảm bề mặt tấn công, dễ audit | [04](04-nguyen-tac-don-gian.md) |
| D2 | Xây trên `dart:io`/Relic/Shelf, không tự viết HTTP parser | Tái sử dụng code đã kiểm chứng | [02](02-canh-tranh-va-khac-biet.md) |
| D3 | Không reflection, không deserialization động | Tránh lớp lỗi kiểu React2Shell | [03](03-bao-mat.md) |
| D4 | Mặc định an toàn: giới hạn input, CORS đóng, auth bắt buộc | Bài học từ CVE framework lớn | [03](03-bao-mat.md) |
| D5 | FFI/native chỉ ở package tùy chọn, luôn có fallback Dart | Giữ core đơn giản và an toàn | [05](05-ffi-native.md) |
| D6 | Multi-isolate (worker pool, shared cache) là package riêng | Giải quyết nhược điểm lớn nhất của Dart | [02](02-canh-tranh-va-khac-biet.md) |
| D7 | Sinh OpenAPI và client là package riêng | Giá trị cho team không dùng Flutter | [02](02-canh-tranh-va-khac-biet.md) |
| D8 | Không tự làm ORM đầu tiên; tích hợp Drift/`postgres` | Tránh tốn công vào phần khó nhất | [02](02-canh-tranh-va-khac-biet.md) |
| D9 | Kiến trúc module: core nhỏ, module là package tùy chọn, cài qua CLI, đăng ký lúc compile (không nạp plugin động) | Phù hợp Dart AOT, giảm bề mặt tấn công | Thảo luận 2026-12-19 |
| D10 | Tên dự án là Skein | Không trùng package Dart, ý nghĩa khớp module | [07](07-ten-du-an.md) |

## Câu hỏi còn mở

- Mục tiêu dự án: học tập, dùng nội bộ hay open source?
- Chọn nền: Relic hay Shelf?
- Có cần tương thích middleware Shelf không?
- Điểm khác biệt ưu tiên: multi-isolate hay OpenAPI/codegen?
- Giấy phép và mô hình quản trị (nếu open source)?

## Việc cần làm tiếp

1. Đọc và thử Relic, Dart Frog, Serverpod để ghi lại giới hạn thực tế.
2. Viết tài liệu kiến trúc core: thành phần, ranh giới, danh sách "không làm".
3. Prototype: router, middleware, DI, config, giới hạn request.
4. Benchmark ban đầu bằng `wrk`/`oha` (RPS, độ trễ, RAM, cold start).
5. Prototype multi-isolate worker pool với shared cache.
6. Prototype một package native FFI nhỏ và so sánh với bản Dart thuần.
7. Soạn `SECURITY.md` và threat model chi tiết.
8. Xác minh các CVE được trích dẫn trong [03](03-bao-mat.md).

## Mốc thời gian gợi ý

Xem bảng lộ trình trong [02](02-canh-tranh-va-khac-biet.md#6-lộ-trình-gợi-ý).
