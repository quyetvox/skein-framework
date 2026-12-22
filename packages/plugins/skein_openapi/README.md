# skein_openapi

Plugin `[Plugin]` xây dựng tài liệu OpenAPI `3.1.0` JSON và trang HTML tổng quan tự chứa (không phụ thuộc CDN bên ngoài), không có external runtime dependency.

## Cài đặt

```yaml
dependencies:
  skein:
    path: ../../core/skein
  skein_openapi:
    path: ../../plugins/skein_openapi
```

## Sử dụng nhanh

```dart
final doc = OpenApiDocument(title: 'My API', version: '1.0.0', enableBearerAuth: true)
  ..get('/healthz', summary: 'Liveness probe')
  ..post('/orders', summary: 'Create order', requiresAuth: true);

final app = SkeinApp()..use(SkeinOpenApiModule(document: doc));
```

## Bảo mật mặc định

- Tự động HTML-escape mọi `title`, `summary`, `path`, `tags` bằng `HtmlEscape` khi render `/docs`.
- Không tải script/CSS từ CDN bên ngoài.

## Endpoint mặc định

- `GET /openapi.json`: đặc tả OpenAPI `3.1.0`.
- `GET /docs`: trang HTML danh sách endpoint (có thể tắt bằng `enableDocsPage: false`).

## Kiểm thử

```bash
dart analyze --fatal-infos
dart test
```
