# 02. Cạnh tranh và khác biệt hóa

Nguyên tắc rút ra từ nghiên cứu: người dùng chọn hoặc chuyển framework chủ yếu vì **trải nghiệm phát triển (DX)** và **độ đầy đủ của hệ sinh thái**, hiếm khi vì tốc độ thô.

## 1. Đối thủ hiện tại

| Framework | Định vị | Điểm yếu có thể khai thác |
|---|---|---|
| **Serverpod** | Full-stack "Rails cho Flutter": ORM PostgreSQL, migration, auth, WebSocket, cron, client sinh tự động | Cứng nhắc, bắt buộc codegen YAML và PostgreSQL; nặng cho microservice |
| **Dart Frog** | Tối giản, định tuyến theo file (kiểu Next.js/Express); chuyển sang cộng đồng quản lý | Không có ORM, DI, auth, queue; phải tự ghép |
| **Shelf** | Nền tảng HTTP middleware do đội Dart bảo trì, hơn 10 năm, ổn định | Chỉ là primitive, không phải framework |
| **Relic** | Router/server hiệu năng cao (trie routing, typed headers/cookies), nằm dưới Serverpod 3+ | Chỉ là engine, không phải framework đầy đủ |

**Khoảng trống:** giữa Dart Frog (quá mỏng) và Serverpod (quá nặng và áp đặt) chưa có framework modular kiểu Laravel/NestJS, dùng được từng phần.

## 2. Nỗi đau thật của Dart server-side

1. **Isolate không chia sẻ bộ nhớ**: cache, rate limit, session dùng chung phải qua Redis hoặc workaround (`shared_map`, message passing tốn copy/GC).
2. **ORM phân mảnh**: Drift nghiêng về Flutter/SQLite; ORM của Serverpod khóa vào framework; nhiều package bị bỏ rơi.
3. **Migration yếu**: phụ thuộc `build_runner`, dễ lệch schema giữa model và DB.
4. **Thiếu SDK doanh nghiệp**: Kafka, APM, nhiều hệ thống phải tự viết wrapper.

## 3. Chiến lược khác biệt (chọn 1-2 điểm)

**A. Giải quyết isolate tử tế** (khác biệt kỹ thuật mạnh nhất)
- Worker pool, shared cache, rate limiter, session store xuyên isolate có sẵn.
- Chạy N worker nhưng code vẫn viết như single-thread.

**B. DX kiểu Laravel, modular kiểu NestJS**
- CLI: scaffold, migrate, queue, hot reload.
- DI, config, validation, queue, scheduler, mailer, event, dùng được từng phần.
- Xây trên Relic hoặc Shelf, không viết lại HTTP server.

**C. Type-safety xuyên suốt nhưng không áp đặt**
- Route, request/response, validation có kiểu.
- Tự sinh OpenAPI và client (Dart, TypeScript, Swift).
- Migration sinh từ model, kiểm tra lệch schema trong CI.

**D. Thiết kế thân thiện với AI coding assistant**
- Quy ước cố định, ít magic, cấu trúc dự đoán được, có `llms.txt`.

## 4. Cách thuyết phục người dùng chuyển

1. Time-to-first-API dưới 5 phút (CRUD + DB + auth + OpenAPI chạy ngay).
2. Đường chuyển đổi nhẹ: adapter cho middleware Shelf, chạy cạnh Dart Frog/Serverpod.
3. Một demo "killer": Flutter + backend chung model, Docker image nhỏ, benchmark RAM và cold start (lợi thế ở serverless/Cloud Run).
4. Tài liệu và ví dụ tốt hơn đối thủ.
5. Ổn định: semantic versioning, roadmap công khai, ít breaking change.
6. Thị trường mục tiêu hẹp trước: team Flutter cần backend nhưng không muốn khóa vào Serverpod.

## 5. Điều nên tránh

- Quảng bá "nhanh hơn Go/Rust".
- Tự viết lại HTTP server khi Relic/Shelf đã có.
- Tự làm ORM đầy đủ ngay từ đầu; tích hợp Drift hoặc package `postgres` trước.
- Làm nhiều tính năng khi chưa có người dùng thật.

## 6. Lộ trình gợi ý

| Giai đoạn | Việc |
|---|---|
| Tháng 1-2 | Prototype trên Relic/Shelf: DI, module, validation, CLI; viết 1 app thật |
| Tháng 3-4 | Giải quyết một điểm đau lớn (multi-isolate hoặc OpenAPI + client codegen); benchmark công khai, trung thực |
| Tháng 5-6 | Migration, auth, queue, tài liệu, template; alpha cho 3-5 team Flutter |
| Sau đó | Lắng nghe phản hồi, không mở rộng khi chưa có người dùng thật |

## 7. Định vị đề xuất

> Framework backend modular cho Dart, có DI và CLI kiểu Laravel/NestJS, giải quyết sẵn multi-isolate, sinh OpenAPI và client tự động.
