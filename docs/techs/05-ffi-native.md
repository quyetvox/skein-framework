# 05. Dart FFI và code native (Rust/C/C++)

## Ý tưởng

Dùng `dart:ffi` để gọi Rust/C/C++ cho các tác vụ cần hiệu năng, trong khi phần lớn code vẫn viết bằng Dart.

## Lợi ích

- Mô hình "ngôn ngữ dễ viết cho đa số code, native cho phần nóng": nén, mã hóa, hash, xử lý ảnh, parse nặng.
- Tái sử dụng thư viện sẵn có (SQLite, libsodium, OpenSSL, libvips, zstd), bù cho thiếu package Dart.
- Công cụ: `ffigen` (sinh binding từ header C), native assets/build hooks, `cbindgen` cho Rust, `flutter_rust_bridge`.
- Kết hợp `Isolate` + FFI để chạy tác vụ nặng ở worker, không chặn event loop.

## Lưu ý

1. **Mâu thuẫn với tiêu chí đơn giản và an toàn** ([04](04-nguyen-tac-don-gian.md)): code native mất an toàn bộ nhớ của Dart. Lỗi buffer overflow/use-after-free có thể làm crash hoặc bị khai thác. Rust giảm rủi ro nhưng `unsafe` và ranh giới FFI vẫn là điểm yếu.
2. **Chi phí triển khai tăng**: mất lợi thế "một binary, build nhanh". Phải build theo từng nền tảng/kiến trúc, quản lý `.so`/`.dylib`, glibc so với musl, cần toolchain Rust/C trong CI.
3. **FFI không tự động nhanh hơn**: mỗi lần gọi có chi phí marshalling/copy. Hiệu quả khi tác vụ đủ lớn và dữ liệu truyền ít. Callback native sang Dart cùng isolate có nhiều điểm phức tạp (luồng, vòng đời con trỏ).
4. **Không phải lý do riêng của Dart**: Go (cgo), Node (N-API), Python, Java (JNI/Panama) đều làm được. Đây là lý do bổ trợ.
5. **Độ ổn định API**: native assets/build hooks còn tương đối mới; cần kiểm tra trạng thái hiện tại trong tài liệu Dart trước khi phụ thuộc.

## Thiết kế đề xuất

| Thành phần | Khuyến nghị |
|---|---|
| Core (router, middleware, HTTP) | Thuần Dart, không FFI |
| Package tùy chọn `*_native` (hash, nén, ảnh, crypto) | FFI, tách riêng, **có bản fallback thuần Dart** |
| Thư viện bên thứ ba qua FFI | Chỉ dùng thư viện đã audit, ghim phiên bản |
| Cách gọi | Chạy trong isolate worker, tránh chặn event loop |

Nguyên tắc: **chậm nhưng an toàn theo mặc định, nhanh khi chủ động bật**. Người dùng không cần cài Rust để dùng framework.

## Cách truyền đạt

Tránh "Dart + Rust nhanh như Rust" vì phần HTTP vẫn chạy bằng Dart. Nên nói: thuần Dart để đơn giản và an toàn; khi cần, cắm module native đã đóng gói và kiểm thử.

## Build & cache local (`tool/build_native.dart`)

- Yêu cầu cài Rust/Cargo trên máy build lần đầu (hoặc khi code Rust thay đổi).
- Cache theo SHA-256 (`Cargo.toml`, `Cargo.lock`, `build.rs`, `src/*.rs`, target, `rustc`, `RUSTFLAGS`) — không thay đổi thì bỏ qua `cargo build`.
- **Package framework** (`skein`, `skein_image`, `skein_doc`): stage binary vào `lib/src/native/<platform>/` rồi **tự động xoá `native/target/`** để tiết kiệm ổ đĩa.
- **Package/plugin tự phát triển** (`--path <dir>`): **giữ nguyên `native/target/`** để rebuild nhanh (người dùng tự xoá nếu muốn).

## Việc cần làm

Prototype một package native nhỏ (hash hoặc nén bằng Rust qua FFI), benchmark so với bản Dart thuần để đo lợi ích thực tế trước khi cam kết.
