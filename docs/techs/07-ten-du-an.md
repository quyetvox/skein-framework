# 07. Tên dự án: Skein

**Quyết định (2026-12-19): framework có tên Skein.**

## Ý nghĩa

Skein là cuộn sợi: nhiều sợi (module) quấn lại thành một. Khớp với kiến trúc module nhỏ, ghép được, và với tiêu chí đơn giản của dự án.

## Quá trình chọn tên

| Tên | Kết quả | Lý do |
|---|---|---|
| Quiver | Loại | `quiver` là thư viện tiện ích Dart của Google; còn trùng Quiver.js và một framework TypeScript cùng mục tiêu DI/module |
| Fletch | Loại | `fletch` là framework backend kiểu Express đã có trên pub.dev |
| Nock | Loại | `nock` là thư viện mock HTTP |
| Oche, Vane, Sinew, Plume, Wren, Kestrel | Loại | Đã có package/dự án trùng hoặc dễ nhầm |
| Tern | Loại | `jackc/tern` là công cụ migration PostgreSQL nổi tiếng, xung đột với module ORM |
| Tine, Barb | Dự phòng | Chưa trùng package Dart nhưng tên quá chung |
| **Skein** | **Chọn** | Không trùng package Dart, ý nghĩa khớp kiến trúc |

## Kết quả kiểm tra thực tế (2026-12-19, truy vấn trực tiếp)

| Mục | Kết quả | Ý nghĩa |
|---|---|---|
| pub.dev `skein` | 404 | Còn trống |
| pub.dev `skein_core`, `skein_cli`, `skein_orm`, `skein_auth`, `skein_mail` | 404 | Còn trống |
| GitHub user/org `skein` | 200 | **Đã bị chiếm** |
| GitHub org `skein-dart` | 200 | **Đã bị chiếm** (tạo 01/2022, 2 repo Dart `skein_rest_client`, `skein_rest_dio_client`, cập nhật cuối 12/2022) |
| GitHub org `skein-lang` | 200 | **Đã bị chiếm** (tạo 11/2026, chưa có repo) |
| GitHub org `skein-framework`, `skeinhq`, `getskein` | 404 | Còn trống |

Cách kiểm tra: `curl -s -o /dev/null -w "%{http_code}" https://pub.dev/api/packages/<tên>` (404 = trống). Với GitHub dùng `https://api.github.com/users/<tên>`.

## Rủi ro đã biết

1. **Skein là tên một hàm băm mật mã** (Bruce Schneier, ứng viên SHA-3). Tìm kiếm "skein security/hash" sẽ ra kết quả không liên quan. Nên luôn đi kèm từ khóa "Dart" hoặc "framework".
2. **GitHub `skein` và `skein-dart` đã bị chiếm**: đã chọn organization **`skein-framework`** (repo chính `skein-framework/skein`). Tổ chức `skein-dart` có package Dart cùng tiền tố `skein_*` (đã bỏ hoang từ 2022), có thể gây nhầm lẫn nhẹ.
3. Chưa kiểm tra: tên miền (`skein.dev`, `.io`), nhãn hiệu (USPTO/WIPO), mạng xã hội.

## Quy ước đặt tên đề xuất

| Thành phần | Tên |
|---|---|
| Package lõi | `skein` (đã trống); phương án dự phòng `skein_core` |
| CLI | `skein` (ví dụ `skein new myapp`, `skein module add auth`) |
| Module chính thức | `skein_orm`, `skein_orm_postgres`, `skein_orm_mysql`, `skein_auth`, `skein_mail`, ... |
| Module cộng đồng | Khuyến nghị tiền tố `skein_` và nhãn rõ "community" |

## Việc cần làm

- [ ] Đăng ký GitHub organization `skein-framework` (đã chọn, còn trống, cần đăng ký sớm).
- [ ] Kiểm tra và đăng ký tên miền.
- [ ] Giữ chỗ tên `skein` trên pub.dev bằng bản phát hành đầu tiên (publisher đã xác minh).
- [ ] Tra cứu nhãn hiệu nếu có ý định thương mại.
