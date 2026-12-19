# Skein

A small, modular, secure-by-default backend framework for Dart.

**Skein** is built around three core principles:

1. **Simplicity first** — Small, readable pure-Dart core with zero runtime dependencies and no magic.
2. **Secure by default** — Explicit input limits, security headers out of the box, no reflection, and no dynamic deserialization.
3. **Compile-time modularity** — Compose your backend from explicit `SkeinModule` units (auth, ORM, mail, cache, etc.) without runtime plugin loading.

> **Status:** Early development (`0.0.1-dev.1`). APIs are experimental and subject to change.

## Packages

| Package | Description | Status |
|---|---|---|
| [`skein`](packages/skein) | Core HTTP server, router, middleware, DI container, and module lifecycle | `0.0.1-dev.1` |

## Quick Example

```dart
import 'package:skein/skein.dart';

class HealthModule extends SkeinModule {
  @override
  String get name => 'health';

  @override
  void boot(SkeinApp app) {
    app.router.get('/health', (req) => SkeinResponse.json({'status': 'ok'}));
  }
}

Future<void> main() async {
  final app = SkeinApp()..use(HealthModule());
  await app.start(port: 8080);
}
```

## Documentation

Architecture notes, security research, and design decisions live in [`docs/techs/`](docs/techs/README.md).

## License

MIT — see [LICENSE](LICENSE).
