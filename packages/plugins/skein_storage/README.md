# skein_storage

Plugin `[Plugin]` lưu trữ object/file theo kiến trúc port/adapter (`ObjectStorage`), kèm adapter thật `LocalDiskStorage` lưu trực tiếp trên filesystem, không có external runtime dependency.

## Cài đặt

```yaml
dependencies:
  skein:
    path: ../../core/skein
  skein_storage:
    path: ../../plugins/skein_storage
```

## Sử dụng nhanh

```dart
final storage = LocalDiskStorage(
  Directory('data/uploads'),
  maxFileBytes: 5 * 1024 * 1024,
  allowedContentTypes: {'image/png', 'image/jpeg', 'application/pdf'},
);
final app = SkeinApp()..use(SkeinStorageModule(storage: storage));
```

## Bảo mật mặc định

- `validateObjectKey` chặn path traversal (`..`, `/`, `\`, `//`, `\0`, ký tự lạ).
- `LocalDiskStorage` xác minh lại đường dẫn thực nằm trong `rootDirectory`.
- Giới hạn kích thước (`maxFileBytes`) và allowlist MIME (`allowedContentTypes`).

## Adapter

Sử dụng ngay `LocalDiskStorage` cho local/single-node, hoặc triển khai `ObjectStorage` cho S3/R2/MinIO/GCS.

## Kiểm thử

```bash
dart analyze --fatal-infos
dart test
```
