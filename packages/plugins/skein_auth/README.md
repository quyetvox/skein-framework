# `skein_auth`

> **Loại:** `[Plugin]` — Phụ thuộc `skein` (không lồng plugin khác).

Optional authentication & RBAC authorization **plugin** (`SkeinModule` + middleware) for Skein, built strictly against public `package:skein/skein.dart` APIs (`ADR-009`).

## 1. Mục đích & Phạm vi

- **Làm:** Trích xuất `Bearer` token từ header `Authorization`, gọi `TokenVerifier` do ứng dụng cung cấp, gắn `AuthPrincipal` vào `RequestContext` (`authPrincipalKey`), và kiểm tra quyền bằng `requireAnyRole`.
- **Không làm:** Không tự ký/verify JWT, không kết nối DB session, không lồng plugin khác. Host app tự nối thư viện JWT hoặc DB verifier qua interface `TokenVerifier`.

## 2. Cài đặt & Yêu cầu

```yaml
dependencies:
  skein:
    path: ../../core/skein
  skein_auth:
    path: ../../plugins/skein_auth
```

- Dart SDK: `^3.5.0`
- Zero external runtime dependencies.

## 3. Bắt đầu nhanh (Quick Start)

```dart
import 'package:skein/skein.dart';
import 'package:skein_auth/skein_auth.dart';

final verifier = StaticTokenVerifier({
  'dev-admin-token': const AuthPrincipal(id: 'u1', roles: {'admin'}),
});

final app = SkeinApp()..use(SkeinAuthModule(verifier: verifier));

app.router.get(
  '/admin/stats',
  (SkeinRequest req) {
    final principal = req.requirePrincipal();
    return SkeinResponse.json({'userId': principal.id});
  },
  middleware: [
    requireAuth(verifier),
    requireAnyRole(const {'admin'}),
  ],
);
```

## 4. Cấu hình & Giới hạn bảo mật

- `StaticTokenVerifier` chỉ dành cho **test và phát triển nội bộ**. Khi chạy production, hãy cài đặt `TokenVerifier` riêng (JWT với alg allowlist, kiểm `exp`/`iss`/`aud`, hoặc tra cứu session có hash).
- Luôn truyền và tôn trọng `cancellationToken` trong `verify(...)`.
- Không ghi raw bearer token vào log ứng dụng.
- Không có global singleton: mỗi `SkeinApp` có thể dùng một `SkeinAuthModule` và `TokenVerifier` riêng (`ADR-003`).

## 5. Xử lý lỗi & Debug

| Tình huống | Lỗi ném ra | HTTP Status (mặc định) |
|---|---|---|
| Thiếu header `Authorization: Bearer ...` | `UnauthorizedException` | `401 Unauthorized` |
| Token rỗng hoặc `verifier.verify` trả `null` | `UnauthorizedException` | `401 Unauthorized` |
| Gọi `requireAnyRole` trước `requireAuth` | `UnauthorizedException` | `401 Unauthorized` |
| Không có role nào khớp `allowedRoles` | `ForbiddenException` | `403 Forbidden` |

## 6. Kiểm thử & Triển khai

```bash
cd packages/plugins/skein_auth
dart analyze
dart test
```

Khi viết test cho route có bảo vệ, dùng `SkeinTestClient` từ `skein_testing` và truyền `headers: {'authorization': 'Bearer ...'}`.
