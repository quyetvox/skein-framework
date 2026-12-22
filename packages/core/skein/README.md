# skein

> **Loại:** `[Core]` — Zero runtime dependencies.

A small, modular, secure-by-default backend framework for Dart.

> **Early preview (`0.0.1-dev.1`):** APIs are experimental and will evolve.

## Features

- **Zero runtime dependencies** — Built directly on `dart:io`.
- **Compile-time modules** — Organize features as `SkeinModule` units with explicit dependency ordering and cycle detection.
- **Simple DI container** — Type-safe singletons, lazy singletons, and factories without reflection.
- **Explicit router & middleware** — Path parameters (`:id`), clean `Handler` / `Middleware` composition, and automatic `404` / `405` responses.
- **Secure by default** — Enforces a 1 MB request body limit (`413 Payload Too Large`), request timeouts, and baseline security headers (`X-Content-Type-Options`, `X-Frame-Options`, `Referrer-Policy`).

## Getting Started

Add `skein` to your `pubspec.yaml`:

```yaml
dependencies:
  skein: ^0.0.1-dev.1
```

## Example

```dart
import 'package:skein/skein.dart';

class GreetingModule extends SkeinModule {
  @override
  String get name => 'greeting';

  @override
  void boot(SkeinApp app) {
    app.router.get('/hello/:name', (req) {
      final name = req.param('name') ?? 'world';
      return SkeinResponse.json({'message': 'Hello, $name!'});
    });
  }
}

Future<void> main() async {
  final app = SkeinApp()..use(GreetingModule());
  final server = await app.start(port: 8080);
  print('Listening on http://${server.address.host}:${server.port}');
}
```
