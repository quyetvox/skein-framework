# Hướng dẫn quản lý version & release (Skein monorepo)

Skein dùng mô hình **Independent SemVer**: mỗi package có số version, `CHANGELOG.md` và git tag riêng. Sửa package nào thì chỉ release package đó, không ảnh hưởng các package khác.

## 1. Quy ước version & git tag

- **Định dạng version:** `MAJOR.MINOR.PATCH` (ví dụ `0.1.0`, `0.2.1`, `1.0.0`) hoặc prerelease (`0.1.0-dev.1`, `0.1.0-rc.1`).
  - `patch`: sửa lỗi, tối ưu nội bộ, không đổi API.
  - `minor`: thêm tính năng mới, tương thích ngược.
  - `major`: breaking change.
- **Định dạng git tag:** `<package>-v<version>`
  - Ví dụ: `skein-v0.1.0`, `skein_image-v0.2.0`, `skein_postgres-v0.1.1`.
  - Quy ước này khớp sẵn với workflow [`.github/workflows/release-native.yml`](.github/workflows/release-native.yml).

## 2. Công cụ release (`tool/release.dart`)

Script không cần cài thêm package ngoài, chỉ dùng `dart:io`.

### Xem danh sách tất cả packages

```bash
dart run tool/release.dart --list
```

In ra tên package, version hiện tại, trạng thái `publish_to` (`pub.dev` hoặc `none`) và đường dẫn thư mục.

### Các tuỳ chọn

```bash
dart run tool/release.dart <package> <patch|minor|major|X.Y.Z> [options]
```

| Tùy chọn | Ý nghĩa |
| --- | --- |
| `--list` | Liệt kê toàn bộ packages, version và trạng thái publish |
| `--dry-run` | Xem trước thay đổi, không sửa file và không tạo tag |
| `--tag` | Tạo annotated git tag `<package>-v<version>` (không tự push) |
| `--no-changelog` | Không sửa hoặc tạo file `CHANGELOG.md` |
| `-h`, `--help` | Hiện hướng dẫn nhanh |

**Lưu ý khi bump từ prerelease (ví dụ `0.0.1-dev.1`):**
- `patch` → `0.0.1`
- `minor` → `0.1.0`
- `major` → `1.0.0`
- Hoặc truyền thẳng số version cụ thể, ví dụ `0.1.0`.

Script **không tự `git commit` và không tự `git push`** để bạn kiểm tra trước khi đẩy lên remote.

## 3. Quy trình release 1 package (từng bước)

### Bước 1: Kiểm tra code trước khi release

```bash
# Kiểm tra config CI & các rule chung
dart run tool/ci_check.dart

# Chạy format, analyze, test trong thư mục package cần release
cd packages/hybrid/skein_image
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos
dart test
cd ../../..
```

Nếu là package có Rust (`skein`, `skein_image`, `skein_doc`) và có sửa code Rust:

```bash
dart run tool/build_native.dart --package skein_image
```

*(Package framework sẽ tự xóa `native/target/` sau khi build và stage binary để tiết kiệm dung lượng.)*

### Bước 2: Chạy thử bằng `--dry-run`

```bash
dart run tool/release.dart skein_image 0.1.0 --dry-run --tag
```

### Bước 3: Bump version & tạo tag

```bash
dart run tool/release.dart skein_image 0.1.0 --tag
```

Script sẽ:
1. Cập nhật dòng `version:` trong `packages/<group>/<pkg>/pubspec.yaml`.
2. Thêm mục `## 0.1.0` ở đầu `CHANGELOG.md` (tự tạo file nếu chưa có).
3. Tạo git tag `skein_image-v0.1.0`.

### Bước 4: Viết nội dung `CHANGELOG.md`

Mở `CHANGELOG.md` của package vừa bump, thay dòng `- TBD` bằng tóm tắt ngắn gọn thay đổi:

```markdown
## 0.1.0

- Thêm hỗ trợ format ảnh WebP và AVIF.
- Giảm thời gian decode ảnh lớn.
```

### Bước 5: Commit & push

```bash
git add packages/hybrid/skein_image
git commit -m "chore(skein_image): release v0.1.0"
git push
git push origin skein_image-v0.1.0
```

> **Lưu ý:** Nếu chưa chạy `--tag` ở Bước 3, bạn có thể tạo tag sau khi commit xong:
> ```bash
> git tag -a skein_image-v0.1.0 -m "skein_image v0.1.0"
> git push origin skein_image-v0.1.0
> ```

## 4. Publish lên pub.dev (khi sẵn sàng)

Hiện tại chỉ `packages/core/skein` là không có `publish_to: none`. Khi muốn đưa một package khác (plugin/lib/hybrid) lên pub.dev:

1. Xóa dòng `publish_to: none` trong `pubspec.yaml` của package đó.
2. Đổi dependency nội bộ từ `path:` sang version constraint tương thích, ví dụ:
   ```yaml
   dependencies:
     skein: ^0.1.0
   ```
3. Kiểm tra trước khi publish:
   ```bash
   cd packages/<group>/<pkg>
   dart pub publish --dry-run
   ```
4. Publish:
   ```bash
   dart pub publish
   ```

> Với các package phụ thuộc `skein`, bạn chỉ cần release lại plugin khi có thay đổi tương ứng hoặc khi `skein` có breaking change.

## 5. Xử lý khi đánh nhầm tag

**Tag chưa push lên remote:**
```bash
git tag -d skein_image-v0.1.0
```

**Tag đã push lên remote:**
```bash
git tag -d skein_image-v0.1.0
git push origin :refs/tags/skein_image-v0.1.0
```

Sau đó sửa lại commit/version và tạo tag mới đúng.

## 6. Ví dụ nhanh theo nhóm

```bash
# Release core
dart run tool/release.dart skein 0.1.0 --tag

# Release 1 hybrid package (có Rust)
dart run tool/build_native.dart --package skein_doc
dart run tool/release.dart skein_doc 0.1.0 --tag

# Release 1 plugin pure Dart (chỉ patch bug)
dart run tool/release.dart skein_postgres patch --tag

# Release không đụng CHANGELOG.md
dart run tool/release.dart skein_cli 0.1.0 --no-changelog --tag
```
