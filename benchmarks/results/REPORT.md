# Cross-Framework Benchmark Report

- **Date:** 2026-12-22T08:44:30Z
- **Platform:** `Darwin 25.6.0 (arm64)`
- **Logical CPUs:** `8` | **CPU Pinning Active (`taskset`):** `False`
- **Runs per target:** `1` (reporting median)
- **Test 1 (1 vCPU):** Ramp-up `10s` + Steady-state `30s`, concurrency `32`
- **Test 2 (2 vCPU):** Duration `4s`, hash concurrency `4`, `/healthz` interval `15ms`, PBKDF2-HMAC-SHA256 `20,000` iters

## Test 1 — JSON API (`1 vCPU`, Ramp-up + Steady-state)

| Framework | Cold Start (ms) | Binary (MiB) | Ramp RPS (`0→10s`) | Steady RPS | Steady p50 (ms) | Steady p95 (ms) | Steady p99 (ms) | Idle RSS (MiB) | Peak RSS (MiB) | Errors |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |

## Test 2 — Mixed Workload: Heavy CPU + `/healthz` (`2 vCPU`)

| Framework | Hash Throughput (req/s) | Hash p50 (ms) | Hash p95 (ms) | `/healthz` p50 (ms) | `/healthz` p95 (ms) | `/healthz` p99 (ms) | `/healthz` max (ms) | Peak RSS (MiB) | Errors |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Skein (Dart AOT, workers=0) | 108.50 | 32.34 | 45.92 | 56.55 | 92.54 | 251.90 | 251.90 | 17.7 | 0 |
| Skein (Dart AOT, workers=2) | 201.75 | 16.75 | 28.60 | 0.66 | 7.30 | 44.26 | 84.70 | 25.4 | 0 |

## Notes

- All servers enforce identical behavior: routing with path/query params, bounded 1 MiB body limit, strict JSON validation, security headers (`x-content-type-options`, `x-frame-options`, `referrer-policy`), masked error responses, and disabled access logging.
- On Linux with `taskset`, Test 1 pins the server to CPU `0` and Test 2 pins the server to CPUs `0,1`.
- If run on Google Colab (shared 2 vCPU VM), treat numbers as reproducible baselines rather than dedicated-hardware claims.
