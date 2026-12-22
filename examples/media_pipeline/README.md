# Media Pipeline Example (`skein_image` + `skein_hash`)

Demonstrates running **two independent CPU-heavy plugins** in parallel on Skein's **single shared Core `Worker` pool** — with zero `WorkerPlugin` boilerplate and centralized prebuilt Rust library lookup (`nativeDir`).

## Run

```bash
dart pub get
SKEIN_WORKERS=2 SKEIN_NATIVE_DIR=native dart run bin/server.dart
```

## Test

```bash
dart test
```

## Endpoints

- `GET /` — service info
- `POST /pipeline/process?w=8&h=8&format=png` — runs `skein_image` (`resizeTask`) + `skein_hash` (`sha256DigestTask`, plus optional `pbkdf2HashTask` when `X-Passphrase` header is set) in parallel via `req.worker.run(...)`
- `POST /crypto/hash` — runs `pbkdf2HashTask` on `req.worker`
- `GET /metrics/worker` — live Core worker pool metrics
- `GET /healthz`, `GET /readyz` — liveness & readiness (includes `worker_pool` when `workers > 0`)
