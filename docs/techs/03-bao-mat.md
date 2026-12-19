# 03. Bảo mật ở các framework hiện đại

Lỗi bảo mật gần đây ở framework lớn ít khi là lỗi cơ bản (SQLi, XSS). Phần lớn đến từ **kiến trúc phức tạp và các lớp "magic"**.

## 1. Nguyên nhân gốc

1. **Deserialization không an toàn** (nghiêm trọng nhất)
   - React Server Components / Next.js: CVE-2025-55182 ("React2Shell"), RCE trước xác thực, CVSS 10.0.
   - Framework tự đóng gói/giải mã props, Server Actions qua HTTP; parser sai là thực thi được code.
   - Ứng dụng không dùng Server Functions vẫn bị ảnh hưởng nếu bundler hỗ trợ giao thức.
2. **Ranh giới tin cậy client/server bị mờ**
   - Code chạy lẫn hai phía, dễ lộ biến môi trường và logic nội bộ.
   - Next.js nhiều lần dính lỗi bypass middleware/phân quyền.
3. **Mỗi lớp phân tích request một kiểu**
   - Ví dụ Spring: proxy/CDN, servlet container (Jetty, Tomcat), WebFlux, DispatcherServlet hiểu header/CORS/cookie khác nhau.
   - Kết quả: auth bypass qua CORS preflight, mất thuộc tính SameSite.
4. **Tính năng "tiện lợi" xử lý input không giới hạn**
   - Ví dụ Laravel: validate email Unicode/IDN tốn CPU/RAM gây DoS.
   - DoS qua parser (JSON, multipart, Unicode, regex) đang tăng.
5. **Bề mặt tấn công lớn do "batteries-included" và dependency**
   - Nhiều code chưa được audit; rủi ro chuỗi cung ứng (npm, Composer).
6. **Độ phổ biến**
   - Framework lớn bị soi nhiều nên có nhiều CVE hơn. Framework nhỏ ít CVE không có nghĩa an toàn hơn, chỉ là ít người kiểm tra.

> [!WARNING]
> Một số số hiệu CVE năm 2026 trong kết quả tìm kiếm tự động trông bất thường (ví dụ CVE-2026-142625, CVE-2026-47892) và **chưa được xác minh**. Kiểm tra trên NVD, GitHub Advisory hoặc trang security của framework trước khi trích dẫn. Riêng CVE-2025-55182 có nhiều nguồn xác nhận.

## 2. Bài học cho framework Dart

- **Không deserialize động qua mạng**: chỉ parse vào schema có kiểu cố định. Dart AOT không có reflection runtime, đây là lợi thế tự nhiên.
- **Giới hạn mặc định**: kích thước body, độ sâu JSON, số field multipart, timeout, rate limit.
- **Một nguồn sự thật cho parse request**: một parser, chuẩn hóa path/header một lần.
- **Secure by default**: CORS đóng; cookie `HttpOnly`, `Secure`, `SameSite`; CSRF bật; header bảo mật (CSP, HSTS).
- **Auth bắt buộc theo mặc định**: route công khai phải khai báo rõ.
- **Ít dependency**: ghim phiên bản, `dart pub audit`/SBOM trong CI.
- **Fuzz test parser**, có `SECURITY.md` và quy trình báo cáo lỗ hổng từ đầu.
- **Thiết kế cho DoS**: một isolate chết hoặc quá tải không được làm sập toàn server.

## 3. Checklist threat model (khởi điểm)

| Bề mặt | Câu hỏi cần trả lời |
|---|---|
| HTTP parsing | Header/path được chuẩn hóa ở đâu? Có nhiều lớp hiểu khác nhau không? |
| Body | Giới hạn kích thước, độ sâu, số field? Timeout đọc? |
| Auth | Mặc định deny? Bypass qua middleware thứ tự sai? |
| CORS/CSRF/Cookie | Mặc định đóng? Thuộc tính cookie an toàn? |
| Dependency | Số lượng, nguồn, tần suất audit? |
| Isolate | Cô lập lỗi, giới hạn tài nguyên mỗi worker? |
| Native/FFI | Xem [05-ffi-native.md](05-ffi-native.md) |
