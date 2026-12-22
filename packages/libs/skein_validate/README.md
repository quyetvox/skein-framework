# `skein_validate`

> **Loại:** `[Lib]` — Thư viện thuần, zero runtime dependencies (không phụ thuộc `skein`).

Minimal, zero-dependency, secure-by-default schema validation **pure Dart library** (`Lib`, không phụ thuộc `skein`, HTTP, hay DI).

## 1. Mục đích & Phạm vi

- **Làm:** Validate cấu trúc dữ liệu (JSON map, query map, config, worker input DTO) bằng schema fluent gọn nhẹ (`string`, `integer`, `number`, `boolean`, `array`, `object`, `.optional()`).
- **Không làm:** Không dùng reflection, không codegen, không phụ thuộc `SkeinApp` hay `package:skein`. Tái sử dụng được ở HTTP route, worker task, CLI tool, và plugin khác.

## 2. Cài đặt & Yêu cầu

```yaml
dependencies:
  skein_validate:
    path: ../../libs/skein_validate
```

- Dart SDK: `^3.5.0`
- Zero runtime dependencies.

## 3. Bắt đầu nhanh (Quick Start)

```dart
import 'package:skein_validate/skein_validate.dart';

final createUserSchema = Schema.object({
  'email': Schema.string().trim().email().max(254),
  'name': Schema.string().trim().min(1).max(100),
  'age': Schema.integer().min(0).max(150).optional(),
  'tags': Schema.array(Schema.string().min(1).max(32), maxLength: 10).optional(),
});

// Không ném exception:
final result = createUserSchema.validate(rawBody);
if (!result.isValid) {
  // result.issues -> List<FieldIssue> (path, code, message)
}

// Hoặc ném ValidationException:
final data = createUserSchema.parseOrThrow(rawBody);
```

## 4. Cấu hình & Giới hạn bảo mật

| Cơ chế | Mặc định | Mục đích bảo mật |
|---|---|---|
| `unknownKeys` trên `Schema.object` | `UnknownKeyPolicy.reject` | Chặn mass assignment (có thể chọn `strip` hoặc `allow`). |
| `maxDepth` trên `validate` / `parseOrThrow` | `16` | Chặn JSON lồng sâu gây stack overflow / DoS. |
| `maxLength` trên `Schema.array` | `1000` | Chặn mảng quá lớn gây tốn bộ nhớ/CPU. |
| `email()` | tự giới hạn `max(254)` | Chặn chuỗi quá dài trước khi chạy regex. |
| `NumberSchema` | từ chối `NaN` / `Infinity` | Chỉ chấp nhận số hữu hạn hợp lệ. |
| `FieldIssue.message` | không echo raw value | Ngăn rò password/token vào log hoặc response `422`. |

## 5. Xử lý lỗi & Debug

Mỗi lỗi là `FieldIssue(path, code, message)`:
- `required`, `invalid_type`, `unknown_field`, `max_depth_exceeded`
- `too_short`, `too_long`, `too_small`, `too_large`, `invalid_email`

Ở Host App, bắt `ValidationException` và trả Problem Details `422`:

```dart
try {
  final body = createUserSchema.parseOrThrow(await req.readJson());
  return SkeinResponse.json(body);
} on ValidationException catch (e) {
  return SkeinResponse.json(
    {
      'title': 'Validation failed',
      'status': 422,
      'issues': e.toJson(),
    },
    statusCode: 422,
  );
}
```

## 6. Kiểm thử & Triển khai

```bash
cd packages/libs/skein_validate
dart analyze
dart test
```
