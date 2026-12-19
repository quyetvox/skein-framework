# Tài liệu nghiên cứu kỹ thuật

Tổng hợp các nghiên cứu ban đầu cho dự án **Skein**, framework backend bằng Dart. Ngày tổng hợp: 2026-12-19.

## Mục lục

| # | Tài liệu | Nội dung |
|---|---|---|
| 01 | [Đánh giá ý tưởng](01-danh-gia-y-tuong.md) | Điểm mạnh, điểm yếu, rủi ro khi xây framework backend bằng Dart |
| 02 | [Cạnh tranh và khác biệt hóa](02-canh-tranh-va-khac-biet.md) | Hiện trạng Serverpod, Dart Frog, Shelf, Relic; chiến lược khác biệt |
| 03 | [Bảo mật framework hiện đại](03-bao-mat.md) | Nguyên nhân lỗi bảo mật ở framework lớn và bài học |
| 04 | [Nguyên tắc đơn giản](04-nguyen-tac-don-gian.md) | Tiêu chí "càng đơn giản càng ít rủi ro" và cách áp dụng |
| 05 | [Dart FFI và code native](05-ffi-native.md) | Dùng Rust/C/C++ qua FFI cho tác vụ hiệu năng |
| 06 | [Quyết định và lộ trình](06-quyet-dinh-va-lo-trinh.md) | Tổng kết định vị, quyết định thiết kế, việc cần làm tiếp |
| 07 | [Tên dự án: Skein](07-ten-du-an.md) | Quá trình chọn tên, kiểm tra trùng lặp, quy ước đặt tên |

## Tóm tắt một đoạn

Ý tưởng khả thi nhưng không nên định vị là "thay thế Go/Rust". Khoảng trống thị trường là framework **nhỏ, modular, an toàn theo mặc định**, nằm giữa Dart Frog (quá mỏng) và Serverpod (quá nặng, áp đặt). Điểm khác biệt tiềm năng: giải quyết sẵn bài toán multi-isolate, sinh OpenAPI/client tự động, bảo mật mặc định. FFI native là cơ chế mở rộng tùy chọn, không thuộc core.

## Lưu ý về nguồn

Nội dung dựa trên các lượt tìm kiếm web (tổng hợp tự động) và đánh giá kỹ thuật. Một số số hiệu CVE năm 2026 chưa được xác minh; cần kiểm tra trên NVD hoặc GitHub Advisory trước khi trích dẫn. Chi tiết xem [03-bao-mat.md](03-bao-mat.md).
