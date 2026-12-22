# Cross-Framework Backend Benchmarks

Reproducible benchmark suite comparing **Skein (Dart AOT)** against major backend frameworks using the exact same contract, resource caps, and fixed duration.

## Fairness Rules

1. **Same environment & resource caps**
   - **Test 1 (JSON API):** Pinned to **`1 vCPU`** (`taskset -c 0` on Linux; `WORKERS=0` for Skein) so single-event-loop runtimes (Skein, Shelf, Node.js) are compared fairly per core against multi-threaded runtimes (Go, Rust).
   - **Test 2 (Mixed Workload — Heavy CPU + `/healthz`):** Pinned to **`2 vCPU`** (`taskset -c 0,1` on Linux) so Skein can run its Core `Worker` isolate pool (`WORKERS=2` and optional `WORKERS=0` baseline) alongside Go, Rust, Node.js, and Python.
2. **Same contract (apples-to-apples)**
   - `GET /healthz` → `200 {"ok":true}`
   - `GET /v1/items/:id?verbose=true` → path param + query param + JSON + security headers (`x-content-type-options`, `x-frame-options`, `referrer-policy`)
   - `POST /v1/orders` → bounded body (`1 MiB`), JSON parse, strict field validation (`customerId`, `sku`, `quantity` in `[1, 1000]`), `201 Created` JSON or safe `400`/`413` error without stack traces
   - `POST /v1/hash` → `PBKDF2-HMAC-SHA256` (`password`, `salt`, `iterations`, default `20000`, max `200000`, derived key 32 bytes) returning lowercase hex digest
   - Access logging disabled on every server during measurement.
3. **Measure Ramp-up AND Steady-state (no discarded warm-up)**
   - Test 1 runs **`40s` continuous** immediately after the server binds its port:
     - **`0s → 10s` (Ramp-up / Autoscale spike):** evaluates how fast each runtime reaches full speed after cold start.
     - **`10s → 40s` (Steady-state):** evaluates sustained throughput, tail latency (`p50`/`p95`/`p99`), and GC pauses.
   - Repeated **`3` times** per server (default `--runs 3`; configurable for quick checks).

## Frameworks

| ID | Stack | Runtime Mode |
| --- | --- | --- |
| `skein` | Dart (`skein` + `skein_hash`) | AOT (`dart compile exe`) |
| `shelf` | Dart (`shelf` + `shelf_router`) | AOT (`dart compile exe`) |
| `go-chi` | Go (`chi/v5` + `x/crypto/pbkdf2`) | Native binary |
| `node-fastify` | Node.js (`fastify` + `node:crypto`) | V8 JIT |
| `python-fastapi` | Python (`fastapi` + `uvicorn` + `hashlib`) | CPython |
| `rust-axum` | Rust (`axum` + `pbkdf2` + `sha2`) | Native `--release` |

## Directory Layout

```text
benchmarks/
├── README.md
├── colab_benchmark.ipynb     # Ready-to-run Google Colab notebook + matplotlib charts
├── run_benchmarks.py         # Zero-dep Python 3 orchestrator (Test 1 + Test 2 + JSON/MD report)
└── servers/
    ├── skein/                # Skein AOT server (supports WORKERS env var)
    ├── shelf/                # Shelf AOT baseline server
    ├── go_chi/               # Go chi/v5 server
    ├── node_fastify/         # Node.js Fastify server
    ├── python_fastapi/       # Python FastAPI server
    └── rust_axum/            # Rust Axum server
```

## Quick Start

```bash
# Run full suite (requires installed toolchains; missing ones are skipped automatically)
python3 benchmarks/run_benchmarks.py --runs 3

# Quick smoke run (1 iteration, shorter duration)
python3 benchmarks/run_benchmarks.py --runs 1 --test1-ramp 3 --test1-steady 5 --test2-duration 8

# Filter specific targets
python3 benchmarks/run_benchmarks.py --targets skein,go-chi,node-fastify
```

Outputs are written to `benchmarks/results/`:
- `results.json` — raw per-second series, percentiles, cold start, RSS, binary sizes, machine metadata
- `REPORT.md` — summary tables ready for review or publishing

## Caveat on Google Colab

Google Colab is great for **reproducible baseline runs** and sharing a one-click notebook, but its free tier is a shared VM with **noisy neighbors** and only 2 vCPU total. For published marketing or release claims, re-run the exact same `run_benchmarks.py` script on a dedicated VM (ideally with the load generator on a separate host).
