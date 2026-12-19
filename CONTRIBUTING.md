# Contributing to Skein

Thank you for your interest in contributing to Skein!

## Principles

Before opening a PR, please keep Skein's core principles in mind:

- Keep the core (`packages/skein`) small, readable, and dependency-free.
- Prefer explicit APIs over reflection or hidden magic.
- Enforce safe defaults (input size limits, timeouts, strict validation).

## Development

```bash
cd packages/skein
dart pub get
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos
dart test
```
