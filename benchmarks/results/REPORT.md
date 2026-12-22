# Cross-Framework Benchmark Report

- **Date:** 2026-12-22T10:11:39Z
- **Platform:** `Linux 6.6.159+ (x86_64)`
- **Logical CPUs:** `2` | **CPU Pinning Active (`taskset`):** `True`
- **Runs per target:** `3` (reporting median)
- **Test 1 (1 vCPU):** Ramp-up `10s` + Steady-state `30s`, concurrency `32`
- **Test 2 (2 vCPU):** Duration `20s`, hash concurrency `4`, `/healthz` interval `15ms`, PBKDF2-HMAC-SHA256 `20,000` iters

## Test 1 — JSON API (`1 vCPU`, Ramp-up + Steady-state)

| Framework | Cold Start (ms) | Binary (MiB) | Ramp RPS (`0→10s`) | Steady RPS | Steady p50 (ms) | Steady p95 (ms) | Steady p99 (ms) | Idle RSS (MiB) | Peak RSS (MiB) | Errors |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Skein (Dart AOT, workers=0, Rust FFI) | 7.7 | 6.9 | 2731.5 | 2675.6 | 10.88 | 24.48 | 30.85 | 7.5 | 20.1 | 0 |
| Shelf (Dart AOT) | 11.0 | 7.1 | 2707.5 | 2552.6 | 11.58 | 24.19 | 30.43 | 8.0 | 26.6 | 0 |
| Chi (Go) | 8.2 | 7.9 | 3149.2 | 3141.1 | 9.11 | 21.59 | 29.41 | 7.0 | 12.6 | 0 |
| Fastify (Node.js) | 322.6 | n/a (runtime) | 2796.0 | 2985.6 | 9.92 | 21.97 | 29.90 | 75.2 | 87.8 | 0 |
| FastAPI (Python/uvicorn) | 610.6 | n/a (runtime) | 1067.8 | 1146.0 | 27.85 | 45.99 | 56.17 | 51.9 | 54.1 | 0 |
| Axum (Rust) | 7.6 | 2.1 | 3489.7 | 3439.0 | 8.47 | 19.66 | 27.26 | 3.6 | 4.3 | 0 |

## Test 2 — Mixed Workload: Heavy CPU + `/healthz` (`2 vCPU`)

| Framework | Hash Throughput (req/s) | Hash p50 (ms) | Hash p95 (ms) | `/healthz` p50 (ms) | `/healthz` p95 (ms) | `/healthz` p99 (ms) | `/healthz` max (ms) | Peak RSS (MiB) | Errors |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Skein (Dart AOT, workers=0, Rust FFI) | 48.40 | 70.90 | 142.98 | 141.82 | 263.15 | 358.45 | 394.26 | 11.3 | 0 |
| Skein (Dart AOT, workers=2, Rust FFI) | 51.20 | 70.81 | 127.78 | 1.80 | 4.28 | 6.22 | 10.01 | 17.1 | 0 |
| Shelf (Dart AOT) | 8.30 | 438.03 | 792.44 | 867.09 | 1388.19 | 1601.81 | 1601.81 | 13.7 | 0 |
| Chi (Go) | 61.25 | 59.84 | 115.78 | 28.97 | 50.97 | 63.16 | 73.98 | 12.5 | 0 |
| Fastify (Node.js) | 66.30 | 52.51 | 105.64 | 1.75 | 4.82 | 7.52 | 18.38 | 83.6 | 0 |
| FastAPI (Python/uvicorn) | 48.50 | 73.84 | 141.66 | 54.50 | 108.80 | 146.88 | 164.17 | 52.5 | 0 |
| Axum (Rust) | 50.05 | 76.61 | 129.94 | 2.21 | 6.26 | 9.17 | 13.41 | 4.0 | 0 |

## Notes

- All servers enforce identical behavior: routing with path/query params, bounded 1 MiB body limit, strict JSON validation, security headers (`x-content-type-options`, `x-frame-options`, `referrer-policy`), masked error responses, and disabled access logging.
- On Linux with `taskset`, Test 1 pins the server to CPU `0` and Test 2 pins the server to CPUs `0,1`.
- If run on Google Colab (shared 2 vCPU VM), treat numbers as reproducible baselines rather than dedicated-hardware claims.
