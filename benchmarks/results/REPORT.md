# Cross-Framework Benchmark Report

- **Date:** 2026-12-22T07:57:16Z
- **Platform:** `Darwin 25.6.0 (arm64)`
- **Logical CPUs:** `8` | **CPU Pinning Active (`taskset`):** `False`
- **Runs per target:** `1` (reporting median)
- **Test 1 (1 vCPU):** Ramp-up `2s` + Steady-state `3s`, concurrency `32`
- **Test 2 (2 vCPU):** Duration `4s`, hash concurrency `4`, `/healthz` interval `15ms`, PBKDF2-HMAC-SHA256 `20,000` iters

## Test 1 — JSON API (`1 vCPU`, Ramp-up + Steady-state)

| Framework | Cold Start (ms) | Binary (MiB) | Ramp RPS (`0→2s`) | Steady RPS | Steady p50 (ms) | Steady p95 (ms) | Steady p99 (ms) | Idle RSS (MiB) | Peak RSS (MiB) | Errors |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Skein (Dart AOT, workers=0) | 874.9 | 4.9 | 9590.5 | 10227.3 | 2.65 | 7.24 | 10.00 | 15.6 | 25.0 | 0 |

## Test 2 — Mixed Workload: Heavy CPU + `/healthz` (`2 vCPU`)

| Framework | Hash Throughput (req/s) | Hash p50 (ms) | Hash p95 (ms) | `/healthz` p50 (ms) | `/healthz` p95 (ms) | `/healthz` p99 (ms) | `/healthz` max (ms) | Peak RSS (MiB) | Errors |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Skein (Dart AOT, workers=0) | 21.25 | 192.75 | 213.78 | 338.59 | 358.56 | 358.56 | 358.56 | 20.0 | 0 |
| Skein (Dart AOT, workers=2) | 39.50 | 97.97 | 130.68 | 0.65 | 1.79 | 8.65 | 34.08 | 26.5 | 0 |

## Notes

- All servers enforce identical behavior: routing with path/query params, bounded 1 MiB body limit, strict JSON validation, security headers (`x-content-type-options`, `x-frame-options`, `referrer-policy`), masked error responses, and disabled access logging.
- On Linux with `taskset`, Test 1 pins the server to CPU `0` and Test 2 pins the server to CPUs `0,1`.
- If run on Google Colab (shared 2 vCPU VM), treat numbers as reproducible baselines rather than dedicated-hardware claims.
