# 04. Nguyên tắc "càng đơn giản càng ít rủi ro"

## Đánh giá

Đây là nguyên tắc kỹ thuật được công nhận (giảm bề mặt tấn công, KISS). Phù hợp với phân tích ở [03-bao-mat.md](03-bao-mat.md): phần lớn lỗi nặng đến từ lớp "magic" phức tạp. Có thể dùng làm định vị khác biệt.

## Chỉnh lại ví dụ Linux vs Windows

Ví dụ này không hoàn toàn chính xác nếu dùng để quảng bá:
- Linux không "ít lỗi vì đơn giản": kernel rất lớn và có nhiều CVE mỗi năm.
- Khác biệt thật nằm ở mô hình thiết kế (quyền hạn, tách tiến trình), mã nguồn mở được soi nhiều, và thị phần (Windows desktop là mục tiêu lớn hơn).
- Ví dụ tốt hơn: OpenBSD, SQLite, thư viện chuẩn Go, nginx (phạm vi rõ, ít tính năng).

## Giới hạn

1. **Đơn giản phía người dùng không bằng đơn giản bên trong.** Laravel dễ dùng nhưng phức tạp bên dưới. Cần đơn giản cả hai phía: ít code, ít khái niệm, ít dependency.
2. **Ít tính năng phải đi cùng thiết kế an toàn.** Dart Frog/Shelf tối giản nhưng an toàn phụ thuộc người dùng tự cấu hình.
3. **Mâu thuẫn với nhu cầu người dùng** (ORM, auth, queue). Nếu bỏ hết, họ ghép package ngoài và rủi ro quay lại. Phải quyết định rõ cái gì thuộc core.
4. **Không tự viết lại thứ đã được kiểm chứng.** HTTP parser là nơi hay có lỗi nặng; tái sử dụng `dart:io` HttpServer.

## Áp dụng thành thiết kế

- **Core nhỏ**: router, middleware, request/response, config. Mục tiêu khoảng 3-5 nghìn dòng, một người đọc hết được.
- **Mọi thứ khác là package tùy chọn** (auth, DB, queue), audit riêng.
- **Không reflection, không magic, không giao thức tự chế**: route/handler là code Dart thường, truy vết bằng "go to definition".
- **Ít dependency**: core lý tưởng chỉ phụ thuộc SDK Dart; mỗi dependency cần lý do bằng văn bản.
- **Một cách làm cho mỗi việc.**
- **Mặc định an toàn, nới lỏng phải khai báo rõ.**
- **Hành vi dự đoán được**: lỗi rõ ràng, không hành động ngầm.

## Cách đo "đơn giản"

- Số dòng code core, số dependency, số khái niệm cần học (dưới 10).
- Thời gian một người lạ đọc hiểu luồng request.
- Số CVE và thời gian vá, công khai trong `SECURITY.md`.

## Tuyên ngôn định vị

> Một framework backend Dart nhỏ, đọc hết được trong một buổi chiều, không magic, an toàn theo mặc định, mở rộng bằng package riêng.

## Rủi ro

Cạnh tranh "nhỏ và đơn giản" là đối đầu trực tiếp Shelf, Dart Frog, Relic. Khác biệt phải nằm ở **an toàn mặc định, kiểu dữ liệu rõ ràng, trải nghiệm tích hợp**, không chỉ ở "nhỏ".
