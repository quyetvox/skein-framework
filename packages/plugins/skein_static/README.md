# skein_static

Secure-by-default static file serving middleware and `SkeinModule` for Skein.

## Features

- Safe MIME type lookup (`application/octet-stream` fallback, respects Skein's `x-content-type-options: nosniff`).
- Canonical path containment guarding against `..`, percent-encoded traversal (`%2e%2e`), backslashes, NUL bytes, and symlink escapes.
- Dotfiles (`.env`, `.git`, ...) blocked by default (`allowDotfiles: false`).
- Streaming `GET` responses via `SkeinResponse.stream`, `HEAD` support, `ETag` / `If-None-Match` (`304 Not Modified`), and configurable `Cache-Control`.
- Optional `urlPrefix`, directory `index.html`, `spaFallback`, and `excludePrefixes`.

## Usage

```dart
final app = SkeinApp()
  ..use(
    SkeinStaticModule(
      StaticFilesConfig(
        rootDir: 'public',
        spaFallback: true,
        excludePrefixes: const ['/api', '/healthz', '/readyz', '/metrics'],
      ),
    ),
  );
```
