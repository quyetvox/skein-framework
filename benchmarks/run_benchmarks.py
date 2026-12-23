#!/usr/bin/env python3
"""Zero-dependency cross-framework benchmark runner for Skein.

Test 1 (1 vCPU): Continuous Ramp-up (0..10s) + Steady-state (10..40s) JSON API.
Test 2 (2 vCPU): Mixed workload — heavy PBKDF2-HMAC-SHA256 + concurrent /healthz probes.

Outputs benchmarks/results/results.json and benchmarks/results/REPORT.md.
"""

from __future__ import annotations

import argparse
import http.client
import json
import math
import os
import platform
import shutil
import signal
import socket
import statistics
import subprocess
import sys
import threading
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parent
SERVERS_DIR = ROOT / "servers"
RESULTS_DIR = ROOT / "results"

ORDER_PAYLOAD = json.dumps(
    {"customerId": "cust-1001", "sku": "sku-pro-plan", "quantity": 3}
).encode("utf-8")

HASH_PAYLOAD = json.dumps(
    {"password": "correct-horse-battery-staple", "salt": "skein-bench-salt", "iterations": 20000}
).encode("utf-8")

JSON_HEADERS = {"Content-Type": "application/json", "Connection": "keep-alive"}


@dataclass
class TargetSpec:
    id: str
    label: str
    runtime: str
    cmd: list[str]
    cwd: Path
    binary_path: Path | None
    env_1c: dict[str, str]
    env_2c: dict[str, str]


def free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return int(s.getsockname()[1])


def percentile(values: list[float], p: float) -> float:
    if not values:
        return 0.0
    ordered = sorted(values)
    idx = min(len(ordered) - 1, max(0, int(math.floor(len(ordered) * p))))
    return ordered[idx]


def read_rss_mib(pid: int) -> float:
    # Linux /proc/<pid>/status
    status_path = Path(f"/proc/{pid}/status")
    if status_path.exists():
        try:
            for line in status_path.read_text().splitlines():
                if line.startswith("VmRSS:"):
                    kb = int(line.split()[1])
                    return kb / 1024.0
        except OSError:
            pass
    # macOS / POSIX fallback via ps
    try:
        out = subprocess.check_output(
            ["ps", "-o", "rss=", "-p", str(pid)], text=True, stderr=subprocess.DEVNULL
        ).strip()
        if out:
            return int(out) / 1024.0
    except (subprocess.SubprocessError, ValueError):
        pass
    return 0.0


def wrap_taskset(cmd: list[str], cpus: str) -> list[str]:
    if shutil.which("taskset") and platform.system() == "Linux":
        return ["taskset", "-c", cpus, *cmd]
    return cmd


def run_build(cmd: list[str], cwd: Path, label: str) -> bool:
    print(f"[build] {label}: {' '.join(cmd)}", flush=True)
    proc = subprocess.run(cmd, cwd=str(cwd), capture_output=True, text=True)
    if proc.returncode != 0:
        print(f"[build] SKIP {label} (exit {proc.returncode}): {proc.stderr.strip()[:400]}", flush=True)
        return False
    return True


def build_targets(selected: set[str] | None) -> tuple[list[TargetSpec], list[TargetSpec]]:
    """Build available targets and return (test1_targets, test2_targets)."""
    def want(tid: str) -> bool:
        return selected is None or tid in selected

    test1: list[TargetSpec] = []
    test2: list[TargetSpec] = []

    # 1. Skein (Dart AOT + libskein_runtime async thread pool + Rust FFI skein_hash)
    if want("skein") or want("skein-rt1"):
        if shutil.which("dart"):
            rt_native_dir = ROOT.parent / "packages" / "core" / "skein" / "native"
            rt_lib_name = (
                "libskein_runtime.dylib"
                if platform.system() == "Darwin"
                else "skein_runtime.dll"
                if platform.system() == "Windows"
                else "libskein_runtime.so"
            )
            rt_lib_path = rt_native_dir / "target" / "release" / rt_lib_name
            rt_ok = False
            if shutil.which("cargo") and rt_native_dir.exists():
                rt_ok = run_build(
                    ["cargo", "build", "--release"], rt_native_dir, "libskein_runtime"
                ) and rt_lib_path.exists()
            if rt_ok:
                print(f"[build] libskein_runtime: OK ({rt_lib_path})", flush=True)
            else:
                print("[build] WARNING: libskein_runtime not built (sync fallback)", flush=True)

            hash_native_dir = ROOT.parent / "packages" / "hybrid" / "skein_hash" / "native"
            lib_name = (
                "libskein_hash_native.dylib"
                if platform.system() == "Darwin"
                else "skein_hash_native.dll"
                if platform.system() == "Windows"
                else "libskein_hash_native.so"
            )
            hash_lib_path = hash_native_dir / "target" / "release" / lib_name
            hash_native_ok = False
            if shutil.which("cargo") and hash_native_dir.exists():
                hash_native_ok = run_build(
                    ["cargo", "build", "--release"], hash_native_dir, "skein_hash Rust FFI"
                ) and hash_lib_path.exists()
            if hash_native_ok:
                print(f"[build] skein_hash backend: NATIVE ({hash_lib_path})", flush=True)
            else:
                print("[build] WARNING: skein_hash backend falling back to PURE DART!", flush=True)

            hash_env = (
                {
                    "SKEIN_HASH_NATIVE_LIB": str(hash_lib_path),
                    "SKEIN_HASH_BACKEND": "native",
                }
                if hash_native_ok
                else {"SKEIN_HASH_BACKEND": "dart"}
            )
            if rt_ok:
                hash_env["SKEIN_RUNTIME_LIB"] = str(rt_lib_path)
            backend_tag = (
                "Async Rust FFI"
                if (hash_native_ok and rt_ok)
                else "Sync Rust FFI"
                if hash_native_ok
                else "Pure Dart"
            )

            d = SERVERS_DIR / "skein"
            bin_path = d / "server_bin"
            if run_build(["dart", "pub", "get"], d, "skein pub get") and run_build(
                ["dart", "compile", "exe", "bin/server.dart", "-o", str(bin_path)],
                d,
                "skein AOT",
            ):
                if want("skein"):
                    spec_auto = TargetSpec(
                        id="skein",
                        label=f"Skein (Dart AOT, {backend_tag}, auto)",
                        runtime="Dart AOT",
                        cmd=[str(bin_path)],
                        cwd=d,
                        binary_path=bin_path,
                        env_1c={"SKEIN_NATIVE_THREADS": "1", **hash_env},
                        env_2c={"SKEIN_NATIVE_THREADS": "2", **hash_env},
                    )
                    test1.append(spec_auto)
                    test2.append(spec_auto)
                if want("skein") or want("skein-rt1"):
                    test2.append(
                        TargetSpec(
                            id="skein-rt1",
                            label=f"Skein (Dart AOT, {backend_tag}, 1 thread)",
                            runtime="Dart AOT",
                            cmd=[str(bin_path)],
                            cwd=d,
                            binary_path=bin_path,
                            env_1c={"SKEIN_NATIVE_THREADS": "1", **hash_env},
                            env_2c={"SKEIN_NATIVE_THREADS": "1", **hash_env},
                        )
                    )
        else:
            print("[build] SKIP skein (dart not found)", flush=True)

    # 2. Shelf (Dart AOT)
    if want("shelf"):
        if shutil.which("dart"):
            d = SERVERS_DIR / "shelf"
            bin_path = d / "server_bin"
            if run_build(["dart", "pub", "get"], d, "shelf pub get") and run_build(
                ["dart", "compile", "exe", "bin/server.dart", "-o", str(bin_path)],
                d,
                "shelf AOT",
            ):
                spec = TargetSpec(
                    id="shelf",
                    label="Shelf (Dart AOT)",
                    runtime="Dart AOT",
                    cmd=[str(bin_path)],
                    cwd=d,
                    binary_path=bin_path,
                    env_1c={},
                    env_2c={},
                )
                test1.append(spec)
                test2.append(spec)
        else:
            print("[build] SKIP shelf (dart not found)", flush=True)

    # 3. Go chi/v5
    if want("go-chi"):
        if shutil.which("go"):
            d = SERVERS_DIR / "go_chi"
            bin_path = d / "server_bin"
            if run_build(["go", "mod", "tidy"], d, "go-chi mod tidy") and run_build(
                ["go", "build", "-o", str(bin_path), "."], d, "go-chi build"
            ):
                spec = TargetSpec(
                    id="go-chi",
                    label="Chi (Go)",
                    runtime="Go native",
                    cmd=[str(bin_path)],
                    cwd=d,
                    binary_path=bin_path,
                    env_1c={"GOMAXPROCS": "1"},
                    env_2c={"GOMAXPROCS": "2"},
                )
                test1.append(spec)
                test2.append(spec)
        else:
            print("[build] SKIP go-chi (go not found)", flush=True)

    # 4. Node.js Fastify
    if want("node-fastify"):
        if shutil.which("node") and shutil.which("npm"):
            d = SERVERS_DIR / "node_fastify"
            if (d / "node_modules" / "fastify").exists() or run_build(
                ["npm", "install", "--omit=dev", "--no-audit", "--no-fund"],
                d,
                "node-fastify npm install",
            ):
                spec = TargetSpec(
                    id="node-fastify",
                    label="Fastify (Node.js)",
                    runtime="Node V8 JIT",
                    cmd=["node", "server.mjs"],
                    cwd=d,
                    binary_path=None,
                    env_1c={"UV_THREADPOOL_SIZE": "1"},
                    env_2c={"UV_THREADPOOL_SIZE": "2"},
                )
                test1.append(spec)
                test2.append(spec)
        else:
            print("[build] SKIP node-fastify (node/npm not found)", flush=True)

    # 5. Python FastAPI
    if want("python-fastapi"):
        py_check = subprocess.run(
            [sys.executable, "-c", "import fastapi, uvicorn"],
            capture_output=True,
        )
        if py_check.returncode == 0:
            d = SERVERS_DIR / "python_fastapi"
            spec = TargetSpec(
                id="python-fastapi",
                label="FastAPI (Python/uvicorn)",
                runtime="CPython",
                cmd=[sys.executable, "main.py"],
                cwd=d,
                binary_path=None,
                env_1c={},
                env_2c={},
            )
            test1.append(spec)
            test2.append(spec)
        else:
            print("[build] SKIP python-fastapi (fastapi/uvicorn not installed)", flush=True)

    # 6. Rust Axum
    if want("rust-axum"):
        if shutil.which("cargo"):
            d = SERVERS_DIR / "rust_axum"
            bin_path = d / "target" / "release" / "skein_bench_rust_axum"
            if run_build(["cargo", "build", "--release"], d, "rust-axum build"):
                spec = TargetSpec(
                    id="rust-axum",
                    label="Axum (Rust)",
                    runtime="Rust release",
                    cmd=[str(bin_path)],
                    cwd=d,
                    binary_path=bin_path,
                    env_1c={"TOKIO_WORKER_THREADS": "1"},
                    env_2c={"TOKIO_WORKER_THREADS": "2"},
                )
                test1.append(spec)
                test2.append(spec)
        else:
            print("[build] SKIP rust-axum (cargo not found)", flush=True)

    # 7. PHP built-in CLI server
    if want("php-builtin"):
        if shutil.which("php"):
            d = SERVERS_DIR / "php_builtin"
            if (d / "index.php").exists():
                spec = TargetSpec(
                    id="php-builtin",
                    label="Built-in Server (PHP)",
                    runtime="PHP CLI",
                    cmd=["php", "-S", "127.0.0.1:{port}", "index.php"],
                    cwd=d,
                    binary_path=None,
                    env_1c={"PHP_CLI_SERVER_WORKERS": "1"},
                    env_2c={"PHP_CLI_SERVER_WORKERS": "2"},
                )
                test1.append(spec)
                test2.append(spec)
        else:
            print("[build] SKIP php-builtin (php not found)", flush=True)

    # 8. Java JDK HttpServer (zero external deps)
    if want("java-http"):
        if shutil.which("javac") and shutil.which("java"):
            d = SERVERS_DIR / "java_http"
            if (d / "Main.java").exists() and run_build(
                ["javac", "Main.java"], d, "java-http compile"
            ):
                spec = TargetSpec(
                    id="java-http",
                    label="HttpServer (Java)",
                    runtime="JVM",
                    cmd=["java", "-cp", ".", "Main"],
                    cwd=d,
                    binary_path=None,
                    env_1c={"JAVA_THREADS": "1"},
                    env_2c={"JAVA_THREADS": "2"},
                )
                test1.append(spec)
                test2.append(spec)
        else:
            print("[build] SKIP java-http (javac/java not found)", flush=True)

    return test1, test2


def start_server(
    spec: TargetSpec, cpus: str, extra_env: dict[str, str]
) -> tuple[subprocess.Popen[bytes], int, float, float]:
    port = free_port()
    env = os.environ.copy()
    env["PORT"] = str(port)
    env.update(extra_env)
    resolved_cmd = [part.format(port=port) for part in spec.cmd]
    cmd = wrap_taskset(resolved_cmd, cpus)
    t0 = time.perf_counter()
    proc = subprocess.Popen(
        cmd,
        cwd=str(spec.cwd),
        env=env,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=(os.name == "posix"),
    )
    deadline = t0 + 15.0
    while time.perf_counter() < deadline:
        if proc.poll() is not None:
            raise RuntimeError(f"{spec.id} exited early with code {proc.returncode}")
        try:
            conn = http.client.HTTPConnection("127.0.0.1", port, timeout=1.0)
            conn.request("GET", "/healthz")
            resp = conn.getresponse()
            resp.read()
            conn.close()
            if resp.status == 200:
                cold_ms = (time.perf_counter() - t0) * 1000.0
                idle_rss = read_rss_mib(proc.pid)
                return proc, port, cold_ms, idle_rss
        except OSError:
            time.sleep(0.005)
    proc.kill()
    raise RuntimeError(f"{spec.id} did not become ready within 15s")


def stop_server(proc: subprocess.Popen[bytes]) -> None:
    if proc.poll() is not None:
        return
    if os.name == "posix":
        try:
            pgid = os.getpgid(proc.pid)
            os.killpg(pgid, signal.SIGTERM)
        except ProcessLookupError:
            return
    else:
        proc.terminate()
    try:
        proc.wait(timeout=3)
    except subprocess.TimeoutExpired:
        if os.name == "posix":
            try:
                os.killpg(os.getpgid(proc.pid), signal.SIGKILL)
            except ProcessLookupError:
                return
        else:
            proc.kill()
        proc.wait(timeout=3)


def run_test1_once(
    port: int, pid: int, ramp_sec: int, steady_sec: int, concurrency: int
) -> dict[str, Any]:
    total_sec = ramp_sec + steady_sec
    stop_at = time.perf_counter() + total_sec
    start_at = time.perf_counter()

    lock = threading.Lock()
    buckets: dict[int, list[float]] = {s: [] for s in range(total_sec)}
    bucket_errors: dict[int, int] = {s: 0 for s in range(total_sec)}
    peak_rss = read_rss_mib(pid)

    def rss_sampler() -> None:
        nonlocal peak_rss
        while time.perf_counter() < stop_at:
            rss = read_rss_mib(pid)
            if rss > peak_rss:
                peak_rss = rss
            time.sleep(0.25)

    def worker(worker_id: int) -> None:
        conn: http.client.HTTPConnection | None = None
        i = worker_id
        while True:
            now = time.perf_counter()
            if now >= stop_at:
                break
            is_post = (i % 2) == 1
            i += 1
            t0 = now
            ok = False
            try:
                if conn is None:
                    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5.0)
                if is_post:
                    conn.request("POST", "/v1/orders", body=ORDER_PAYLOAD, headers=JSON_HEADERS)
                    resp = conn.getresponse()
                    resp.read()
                    ok = resp.status == 201
                else:
                    conn.request("GET", "/v1/items/42?verbose=true", headers={"Connection": "keep-alive"})
                    resp = conn.getresponse()
                    resp.read()
                    ok = resp.status == 200
            except Exception:
                if conn is not None:
                    try:
                        conn.close()
                    except Exception:
                        pass
                    conn = None
                ok = False
            t1 = time.perf_counter()
            sec = min(total_sec - 1, max(0, int(t0 - start_at)))
            lat_ms = (t1 - t0) * 1000.0
            with lock:
                if ok:
                    buckets[sec].append(lat_ms)
                else:
                    bucket_errors[sec] += 1
        if conn is not None:
            try:
                conn.close()
            except Exception:
                pass

    rss_t = threading.Thread(target=rss_sampler, daemon=True)
    rss_t.start()
    threads = [threading.Thread(target=worker, args=(idx,)) for idx in range(concurrency)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    rss_t.join(timeout=1.0)

    ramp_lats: list[float] = []
    steady_lats: list[float] = []
    ramp_errs = 0
    steady_errs = 0
    per_second: list[dict[str, Any]] = []

    for s in range(total_sec):
        lats = buckets[s]
        errs = bucket_errors[s]
        per_second.append(
            {
                "sec": s,
                "rps": len(lats),
                "errors": errs,
                "p50Ms": round(percentile(lats, 0.50), 3),
                "p95Ms": round(percentile(lats, 0.95), 3),
                "p99Ms": round(percentile(lats, 0.99), 3),
            }
        )
        if s < ramp_sec:
            ramp_lats.extend(lats)
            ramp_errs += errs
        else:
            steady_lats.extend(lats)
            steady_errs += errs

    return {
        "ramp": {
            "rps": round(len(ramp_lats) / max(1, ramp_sec), 1),
            "requests": len(ramp_lats),
            "errors": ramp_errs,
            "p50Ms": round(percentile(ramp_lats, 0.50), 3),
            "p95Ms": round(percentile(ramp_lats, 0.95), 3),
            "p99Ms": round(percentile(ramp_lats, 0.99), 3),
        },
        "steady": {
            "rps": round(len(steady_lats) / max(1, steady_sec), 1),
            "requests": len(steady_lats),
            "errors": steady_errs,
            "p50Ms": round(percentile(steady_lats, 0.50), 3),
            "p95Ms": round(percentile(steady_lats, 0.95), 3),
            "p99Ms": round(percentile(steady_lats, 0.99), 3),
        },
        "peakRssMib": round(peak_rss, 2),
        "perSecond": per_second,
    }


def run_test2_once(
    port: int, pid: int, duration_sec: int, hash_concurrency: int, probe_interval_ms: int
) -> dict[str, Any]:
    stop_at = time.perf_counter() + duration_sec
    lock = threading.Lock()
    hash_lats: list[float] = []
    hash_errors = 0
    probe_lats: list[float] = []
    probe_errors = 0
    peak_rss = read_rss_mib(pid)

    def rss_sampler() -> None:
        nonlocal peak_rss
        while time.perf_counter() < stop_at:
            rss = read_rss_mib(pid)
            if rss > peak_rss:
                peak_rss = rss
            time.sleep(0.25)

    def hash_worker() -> None:
        nonlocal hash_errors
        conn: http.client.HTTPConnection | None = None
        while time.perf_counter() < stop_at:
            t0 = time.perf_counter()
            ok = False
            try:
                if conn is None:
                    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=15.0)
                conn.request("POST", "/v1/hash", body=HASH_PAYLOAD, headers=JSON_HEADERS)
                resp = conn.getresponse()
                resp.read()
                ok = resp.status == 200
            except Exception:
                if conn is not None:
                    try:
                        conn.close()
                    except Exception:
                        pass
                    conn = None
                ok = False
            lat_ms = (time.perf_counter() - t0) * 1000.0
            with lock:
                if ok:
                    hash_lats.append(lat_ms)
                else:
                    hash_errors += 1
        if conn is not None:
            try:
                conn.close()
            except Exception:
                pass

    def health_probe() -> None:
        nonlocal probe_errors
        interval = probe_interval_ms / 1000.0
        while time.perf_counter() < stop_at:
            t0 = time.perf_counter()
            ok = False
            try:
                conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5.0)
                conn.request("GET", "/healthz")
                resp = conn.getresponse()
                resp.read()
                conn.close()
                ok = resp.status == 200
            except Exception:
                ok = False
            lat_ms = (time.perf_counter() - t0) * 1000.0
            with lock:
                if ok:
                    probe_lats.append(lat_ms)
                else:
                    probe_errors += 1
            elapsed = time.perf_counter() - t0
            if elapsed < interval:
                time.sleep(interval - elapsed)

    rss_t = threading.Thread(target=rss_sampler, daemon=True)
    probe_t = threading.Thread(target=health_probe)
    hash_ts = [threading.Thread(target=hash_worker) for _ in range(hash_concurrency)]

    rss_t.start()
    probe_t.start()
    for t in hash_ts:
        t.start()
    for t in hash_ts:
        t.join()
    probe_t.join()
    rss_t.join(timeout=1.0)

    return {
        "hashRps": round(len(hash_lats) / max(1, duration_sec), 2),
        "hashRequests": len(hash_lats),
        "hashErrors": hash_errors,
        "hashP50Ms": round(percentile(hash_lats, 0.50), 3),
        "hashP95Ms": round(percentile(hash_lats, 0.95), 3),
        "healthzCount": len(probe_lats),
        "healthzErrors": probe_errors,
        "healthzP50Ms": round(percentile(probe_lats, 0.50), 3),
        "healthzP95Ms": round(percentile(probe_lats, 0.95), 3),
        "healthzP99Ms": round(percentile(probe_lats, 0.99), 3),
        "healthzMaxMs": round(max(probe_lats) if probe_lats else 0.0, 3),
        "peakRssMib": round(peak_rss, 2),
    }


def med(items: list[float]) -> float:
    return round(float(statistics.median(items)), 2) if items else 0.0


def generate_report(data: dict[str, Any]) -> str:
    meta = data["meta"]
    lines = [
        "# Cross-Framework Benchmark Report",
        "",
        f"- **Date:** {meta['timestamp']}",
        f"- **Platform:** `{meta['system']} {meta['release']} ({meta['machine']})`",
        f"- **Logical CPUs:** `{meta['cpuCount']}` | **CPU Pinning Active (`taskset`):** `{meta['tasksetActive']}`",
        f"- **Runs per target:** `{meta['runs']}` (reporting median)",
        f"- **Test 1 (1 vCPU):** Ramp-up `{meta['test1RampSec']}s` + Steady-state `{meta['test1SteadySec']}s`, concurrency `{meta['test1Concurrency']}`",
        f"- **Test 2 (2 vCPU):** Duration `{meta['test2DurationSec']}s`, hash concurrency `{meta['test2HashConcurrency']}`, `/healthz` interval `{meta['probeIntervalMs']}ms`, PBKDF2-HMAC-SHA256 `20,000` iters",
        "",
        "## Test 1 — JSON API (`1 vCPU`, Ramp-up + Steady-state)",
        "",
        "| Framework | Cold Start (ms) | Binary (MiB) | Ramp RPS (`0→"
        + str(meta["test1RampSec"])
        + "s`) | Steady RPS | Steady p50 (ms) | Steady p95 (ms) | Steady p99 (ms) | Idle RSS (MiB) | Peak RSS (MiB) | Errors |",
        "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |",
    ]
    for row in data["test1"]:
        bin_str = f"{row['binaryMib']:.1f}" if row["binaryMib"] is not None else "n/a (runtime)"
        lines.append(
            f"| {row['label']} | {row['coldStartMs']:.1f} | {bin_str} | "
            f"{row['rampRps']:.1f} | {row['steadyRps']:.1f} | "
            f"{row['steadyP50Ms']:.2f} | {row['steadyP95Ms']:.2f} | {row['steadyP99Ms']:.2f} | "
            f"{row['idleRssMib']:.1f} | {row['peakRssMib']:.1f} | {row['errors']} |"
        )

    lines.extend(
        [
            "",
            "## Test 2 — Mixed Workload: Heavy CPU + `/healthz` (`2 vCPU`)",
            "",
            "| Framework | Hash Throughput (req/s) | Hash p50 (ms) | Hash p95 (ms) | `/healthz` p50 (ms) | `/healthz` p95 (ms) | `/healthz` p99 (ms) | `/healthz` max (ms) | Peak RSS (MiB) | Errors |",
            "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |",
        ]
    )
    for row in data["test2"]:
        lines.append(
            f"| {row['label']} | {row['hashRps']:.2f} | {row['hashP50Ms']:.2f} | {row['hashP95Ms']:.2f} | "
            f"{row['healthzP50Ms']:.2f} | {row['healthzP95Ms']:.2f} | {row['healthzP99Ms']:.2f} | "
            f"{row['healthzMaxMs']:.2f} | {row['peakRssMib']:.1f} | {row['errors']} |"
        )

    lines.extend(
        [
            "",
            "## Notes",
            "",
            "- All servers enforce identical behavior: routing with path/query params, bounded 1 MiB body limit, strict JSON validation, security headers (`x-content-type-options`, `x-frame-options`, `referrer-policy`), masked error responses, and disabled access logging.",
            "- On Linux with `taskset`, Test 1 pins the server to CPU `0` and Test 2 pins the server to CPUs `0,1`.",
            "- If run on Google Colab (shared 2 vCPU VM), treat numbers as reproducible baselines rather than dedicated-hardware claims.",
        ]
    )
    return "\n".join(lines) + "\n"


def main() -> int:
    parser = argparse.ArgumentParser(description="Run cross-framework benchmarks.")
    parser.add_argument("--targets", type=str, default="", help="Comma-separated target IDs")
    parser.add_argument("--runs", type=int, default=3)
    parser.add_argument("--test1-ramp", type=int, default=10)
    parser.add_argument("--test1-steady", type=int, default=30)
    parser.add_argument("--test1-concurrency", type=int, default=32)
    parser.add_argument("--test2-duration", type=int, default=20)
    parser.add_argument("--test2-hash-concurrency", type=int, default=4)
    parser.add_argument("--probe-interval-ms", type=int, default=15)
    parser.add_argument("--skip-test1", action="store_true")
    parser.add_argument("--skip-test2", action="store_true")
    args = parser.parse_args()

    selected = {t.strip() for t in args.targets.split(",") if t.strip()} or None
    test1_targets, test2_targets = build_targets(selected)
    if not test1_targets and not test2_targets:
        print("No runnable benchmark targets found.", file=sys.stderr)
        return 1

    RESULTS_DIR.mkdir(parents=True, exist_ok=True)
    taskset_active = bool(shutil.which("taskset") and platform.system() == "Linux")

    test1_results: list[dict[str, Any]] = []
    if not args.skip_test1:
        for spec in test1_targets:
            print(f"\n=== Test 1 (1 vCPU): {spec.label} ===", flush=True)
            runs_data = []
            cold_starts = []
            idle_rsses = []
            for r in range(args.runs):
                proc, port, cold_ms, idle_rss = start_server(spec, "0", spec.env_1c)
                try:
                    res = run_test1_once(
                        port, proc.pid, args.test1_ramp, args.test1_steady, args.test1_concurrency
                    )
                finally:
                    stop_server(proc)
                cold_starts.append(cold_ms)
                idle_rsses.append(idle_rss)
                runs_data.append(res)
                print(
                    f"  run {r + 1}/{args.runs}: cold={cold_ms:.1f}ms "
                    f"ramp={res['ramp']['rps']}rps steady={res['steady']['rps']}rps "
                    f"p95={res['steady']['p95Ms']}ms p99={res['steady']['p99Ms']}ms "
                    f"peakRSS={res['peakRssMib']}MiB",
                    flush=True,
                )
            bin_mib = (
                round(spec.binary_path.stat().st_size / (1024 * 1024), 2)
                if spec.binary_path and spec.binary_path.exists()
                else None
            )
            test1_results.append(
                {
                    "id": spec.id,
                    "label": spec.label,
                    "runtime": spec.runtime,
                    "binaryMib": bin_mib,
                    "coldStartMs": med(cold_starts),
                    "idleRssMib": med(idle_rsses),
                    "peakRssMib": med([x["peakRssMib"] for x in runs_data]),
                    "rampRps": med([x["ramp"]["rps"] for x in runs_data]),
                    "steadyRps": med([x["steady"]["rps"] for x in runs_data]),
                    "steadyP50Ms": med([x["steady"]["p50Ms"] for x in runs_data]),
                    "steadyP95Ms": med([x["steady"]["p95Ms"] for x in runs_data]),
                    "steadyP99Ms": med([x["steady"]["p99Ms"] for x in runs_data]),
                    "errors": sum(x["ramp"]["errors"] + x["steady"]["errors"] for x in runs_data),
                    "runs": runs_data,
                }
            )

    test2_results: list[dict[str, Any]] = []
    if not args.skip_test2:
        for spec in test2_targets:
            print(f"\n=== Test 2 (2 vCPU): {spec.label} ===", flush=True)
            runs_data = []
            for r in range(args.runs):
                proc, port, _cold_ms, _idle_rss = start_server(spec, "0,1", spec.env_2c)
                try:
                    res = run_test2_once(
                        port,
                        proc.pid,
                        args.test2_duration,
                        args.test2_hash_concurrency,
                        args.probe_interval_ms,
                    )
                finally:
                    stop_server(proc)
                runs_data.append(res)
                print(
                    f"  run {r + 1}/{args.runs}: hash={res['hashRps']}req/s "
                    f"healthz_p95={res['healthzP95Ms']}ms p99={res['healthzP99Ms']}ms "
                    f"max={res['healthzMaxMs']}ms peakRSS={res['peakRssMib']}MiB",
                    flush=True,
                )
            test2_results.append(
                {
                    "id": spec.id,
                    "label": spec.label,
                    "runtime": spec.runtime,
                    "hashRps": med([x["hashRps"] for x in runs_data]),
                    "hashP50Ms": med([x["hashP50Ms"] for x in runs_data]),
                    "hashP95Ms": med([x["hashP95Ms"] for x in runs_data]),
                    "healthzP50Ms": med([x["healthzP50Ms"] for x in runs_data]),
                    "healthzP95Ms": med([x["healthzP95Ms"] for x in runs_data]),
                    "healthzP99Ms": med([x["healthzP99Ms"] for x in runs_data]),
                    "healthzMaxMs": med([x["healthzMaxMs"] for x in runs_data]),
                    "peakRssMib": med([x["peakRssMib"] for x in runs_data]),
                    "errors": sum(x["hashErrors"] + x["healthzErrors"] for x in runs_data),
                    "runs": runs_data,
                }
            )

    payload = {
        "meta": {
            "timestamp": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
            "system": platform.system(),
            "release": platform.release(),
            "machine": platform.machine(),
            "cpuCount": os.cpu_count(),
            "tasksetActive": taskset_active,
            "runs": args.runs,
            "test1RampSec": args.test1_ramp,
            "test1SteadySec": args.test1_steady,
            "test1Concurrency": args.test1_concurrency,
            "test2DurationSec": args.test2_duration,
            "test2HashConcurrency": args.test2_hash_concurrency,
            "probeIntervalMs": args.probe_interval_ms,
        },
        "test1": test1_results,
        "test2": test2_results,
    }

    json_path = RESULTS_DIR / "results.json"
    md_path = RESULTS_DIR / "REPORT.md"
    json_path.write_text(json.dumps(payload, indent=2) + "\n")
    md_path.write_text(generate_report(payload))
    print(f"\nSaved:\n  - {json_path}\n  - {md_path}", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
