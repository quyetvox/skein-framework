# Skein

A small, modular, secure-by-default backend framework for Dart.

> **Status:** Early development (`0.0.1-dev.1`). Working name `Skein` is provisional (see [ADR-010](docs/adr/ADR-010-project-naming.md)). APIs are experimental and subject to change.

## Core Principles

1. **Minimal Core** — Pure-Dart HTTP core (`packages/skein`) with zero runtime dependencies and no reflection.
2. **Secure & Production-Minded Defaults** — Bounded request bodies, slow-read timeout, RFC 9457 Problem Details error masking, security headers, explicit CORS, health/readiness probes, and graceful shutdown.
3. **Compile-Time Modularity** — Compose optional packages (`SkeinModule`) strictly against public Core APIs with zero hidden global singletons.

## Packages

Packages are organized into category subfolders under `packages/` so architecture boundaries are visible directly in the directory tree (see [package-lib-plugin-taxonomy.md](docs/architecture/package-lib-plugin-taxonomy.md)):

```text
packages/
├── core/      # [Core] zero-dependency runtime
├── plugins/   # [Plugin] SkeinModule / middleware / adapters (flat, no nesting)
├── libs/      # [Lib] pure Dart libraries (no dependency on skein)
├── hybrid/    # [Hybrid] pure core (lib/tasks.dart) + thin SkeinModule
└── testing/   # [Test] dev_dependencies only
```

### Core (`packages/core/`)

| Package | Description | Status |
|---|---|---|
| [`skein`](packages/core/skein) | Core HTTP runtime, router/groups, middleware, Problem Details, `RequestContext`, DI, lifecycle, health/readiness, graceful shutdown, cancellation, Core `Worker` pool (`RequestWorker`), `NativeLibraryResolver` | `0.0.1-dev.1` |

### Plugins (`packages/plugins/`)

| Package | Description | Status |
|---|---|---|
| [`skein_postgres`](packages/plugins/skein_postgres) | Bounded PostgreSQL pool, parameterized queries (`skein_query_builder` `executeBuilt`), explicit transactions, readiness check | `0.0.1-dev.1` |
| [`skein_mysql`](packages/plugins/skein_mysql) | Bounded MySQL/MariaDB pool, positional `?` parameterized queries (`skein_query_builder` `executeBuilt`), explicit transactions, readiness check | `0.0.1-dev.1` |
| [`skein_mongo`](packages/plugins/skein_mongo) | Port-based MongoDB client, NoSQL operator-injection guard, bounded `maxLimit`/`maxFilterDepth`, readiness check | `0.0.1-dev.1` |
| [`skein_vector`](packages/plugins/skein_vector) | Port-based Vector DB (`VectorStore`), explicit `DistanceMetric`, dimension/finite-float checks, bounded `InMemoryVectorStore` | `0.0.1-dev.1` |
| [`skein_graphql`](packages/plugins/skein_graphql) | Port-based GraphQL HTTP endpoint with query length/depth/complexity limits, introspection toggle, and error masking | `0.0.1-dev.1` |
| [`skein_cache`](packages/plugins/skein_cache) | Port-based `CacheStore` with bounded LRU/TTL `InMemoryCacheStore` and singleflight stampede protection | `0.0.1-dev.1` |
| [`skein_storage`](packages/plugins/skein_storage) | Port-based `ObjectStorage` with path-traversal/MIME/size guards and real `LocalDiskStorage` adapter | `0.0.1-dev.1` |
| [`skein_openapi`](packages/plugins/skein_openapi) | Zero-dependency OpenAPI 3.1 JSON builder, `/openapi.json`, and self-contained HTML `/docs` page | `0.0.1-dev.1` |
| [`skein_idempotency`](packages/plugins/skein_idempotency) | `Idempotency-Key` middleware preventing duplicate mutations with replay and payload-mismatch `409` detection | `0.0.1-dev.1` |
| [`skein_sqlite`](packages/plugins/skein_sqlite) | SQLite plugin (`skein_query_builder` `SqlDialect.sqlite`), atomic transactions, readiness probe, and real `Sqlite3CliDriver` | `0.0.1-dev.1` |
| [`skein_static`](packages/plugins/skein_static) | Secure-by-default static file serving middleware/module with path-traversal guards, ETag/304, streaming, and SPA fallback | `0.0.1-dev.1` |
| [`skein_auth`](packages/plugins/skein_auth) | Optional Bearer authentication & RBAC authorization middleware | `0.0.1-dev.1` |
| [`skein_rate_limit`](packages/plugins/skein_rate_limit) | Bounded `O(1)` fixed-window rate limiter middleware + `RateLimitStore` port (`trustProxyHeaders: false` default) | `0.0.1-dev.1` |
| [`skein_metrics`](packages/plugins/skein_metrics) | Lightweight Prometheus text-exposition (`0.0.4`) HTTP & Worker metrics with bounded route label cardinality | `0.0.1-dev.1` |
| [`skein_ws`](packages/plugins/skein_ws) | Secure-by-default WebSocket upgrade, Origin/CSWSH guard, connection/IP/message limits, graceful shutdown | `0.0.1-dev.1` |
| [`skein_sse`](packages/plugins/skein_sse) | Server-Sent Events (`text/event-stream`) streaming with CR/LF injection guard, keep-alive, size/count limits | `0.0.1-dev.1` |
| [`skein_jobs`](packages/plugins/skein_jobs) | Port-based background job runner (`JobStore`) with retries, exponential backoff + jitter, visibility timeout, DLQ | `0.0.1-dev.1` |
| [`skein_scheduler`](packages/plugins/skein_scheduler) | UTC-first 5-field cron & interval scheduler with `preventOverlap` and `SchedulerLock` port | `0.0.1-dev.1` |
| [`skein_mail`](packages/plugins/skein_mail) | Port-based transactional email (`MailSender`) with MIME CR/LF injection guard, recipient/attachment limits, metadata-only logging | `0.0.1-dev.1` |

### Libraries — Pure Dart (`packages/libs/`)

| Package | Description | Status |
|---|---|---|
| [`skein_validate`](packages/libs/skein_validate) | Minimal, zero-dependency, secure-by-default schema validation pure Dart library | `0.0.1-dev.1` |
| [`skein_query_builder`](packages/libs/skein_query_builder) | Zero-dependency, immutable, multi-dialect parameterized SQL query builder (`postgres`, `mysql`, `sqlite`) | `0.0.1-dev.1` |
| [`skein_webhook`](packages/libs/skein_webhook) | Pure-Dart HMAC-SHA256 webhook signer/verifier with constant-time compare, secret rotation, and timestamp replay protection | `0.0.1-dev.1` |
| [`skein_cli`](packages/libs/skein_cli) | Zero-dependency CLI inspired by `dart_frog` (`create`, `list`, `generate`, `new`, `dev`, `build`) | `0.0.1-dev.1` |

### Hybrid — Pure Core + Thin `SkeinModule` (`packages/hybrid/`)

| Package | Description | Status |
|---|---|---|
| [`skein_image`](packages/hybrid/skein_image) | Rust-backed FFI image resize plugin (JPEG, PNG, lossy WebP, `maxPixels` header guard, EXIF stripping) | `0.0.1-dev.1` |
| [`skein_hash`](packages/hybrid/skein_hash) | Pure-Dart offload-ready SHA-256 & PBKDF2-HMAC-SHA256 hashing plugin | `0.0.1-dev.1` |

### Testing (`packages/testing/` — `dev_dependencies` only)

| Package | Description | Status |
|---|---|---|
| [`skein_testing`](packages/testing/skein_testing) | Ephemeral-port HTTP test client and assertion helpers | `0.0.1-dev.1` |

## Examples

- [`examples/hello_api`](examples/hello_api) — Minimal Hello API + multi-stage AOT `Dockerfile` (Phase 0)
- [`examples/in_memory_crud`](examples/in_memory_crud) — In-memory CRUD API with validation & CORS (Phase 1)
- [`examples/multi_service`](examples/multi_service) — Multi-service DI, `EnvConfig`, health/readiness, graceful shutdown (Phase 2a)
- [`examples/postgres_crud`](examples/postgres_crud) — PostgreSQL vertical slice CRUD API with transactions (Phase 2b)
- [`examples/image_resize`](examples/image_resize) — Core `Worker` offload + Rust image resize service & benchmark (Phase 3 / ADR-013)
- [`examples/media_pipeline`](examples/media_pipeline) — Parallel `skein_image` + `skein_hash` pipeline on the shared Core `Worker` pool
- [`examples/cli_demo`](examples/cli_demo) — File-based routing & full `skein_cli` workflow demo and test suite
- [`examples/full_stack_demo`](examples/full_stack_demo) — End-to-end app integrating every plugin/lib with real SQLite (`Sqlite3CliDriver`) & disk storage (`LocalDiskStorage`) and full HTTP/WS API tests

## Documentation

- Development Plan: [`docs/PLAN.md`](docs/PLAN.md)
- Architecture & Safety Limits: [`docs/architecture/overview.md`](docs/architecture/overview.md), [`docs/architecture/framework-diagrams.md`](docs/architecture/framework-diagrams.md), [`docs/architecture/package-lib-plugin-taxonomy.md`](docs/architecture/package-lib-plugin-taxonomy.md), [`docs/architecture/http-safety-limits.md`](docs/architecture/http-safety-limits.md)
- Architecture Decision Records: [`docs/adr/README.md`](docs/adr/README.md)
- Guides: [`docs/guides/deployment.md`](docs/guides/deployment.md), [`docs/guides/plugin-authoring.md`](docs/guides/plugin-authoring.md), [`docs/guides/worker-offload-and-rust-plugins.md`](docs/guides/worker-offload-and-rust-plugins.md), [`docs/guides/migrations-with-dbmate.md`](docs/guides/migrations-with-dbmate.md), [`docs/guides/lessons-learned.md`](docs/guides/lessons-learned.md), [`docs/guides/postgres-pool-sizing.md`](docs/guides/postgres-pool-sizing.md)
- Plans & Roadmap: [`docs/plans/plugin-and-lib-roadmap.md`](docs/plans/plugin-and-lib-roadmap.md), [`docs/plans/package-standardization-and-tier1-tasks.md`](docs/plans/package-standardization-and-tier1-tasks.md), [`docs/plans/core-worker-and-dx-polish-plan.md`](docs/plans/core-worker-and-dx-polish-plan.md)
- Benchmarks: [`docs/benchmarks/README.md`](docs/benchmarks/README.md)
- Historical Research Notes: [`docs/techs/README.md`](docs/techs/README.md)

## License

MIT — see [LICENSE](LICENSE).
