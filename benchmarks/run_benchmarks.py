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


def read_host_cpu_ticks() -> dict[str, int] | None:
    """Read aggregate CPU ticks from Linux /proc/stat."""
    stat_path = Path("/proc/stat")
    if not stat_path.exists():
        return None
    try:
        first = stat_path.read_text().splitlines()[0]
        parts = first.split()
        if parts[0] != "cpu" or len(parts) < 8:
            return None
        vals = [int(x) for x in parts[1:]]
        while len(vals) < 8:
            vals.append(0)
        return {
            "user": vals[0],
            "nice": vals[1],
            "system": vals[2],
            "idle": vals[3],
            "iowait": vals[4],
            "irq": vals[5],
            "softirq": vals[6],
            "steal": vals[7],
        }
    except (OSError, ValueError, IndexError):
        return None


def read_proc_cpu_ticks(pid: int) -> int | None:
    """Read utime + stime ticks for pid from Linux /proc/<pid>/stat."""
    stat_path = Path(f"/proc/{pid}/stat")
    if not stat_path.exists():
        return None
    try:
        raw = stat_path.read_text()
        end = raw.rfind(")")
        if end < 0:
            return None
        fields = raw[end + 2 :].split()
        # After '(comm) ', index 11 is utime, index 12 is stime.
        return int(fields[11]) + int(fields[12])
    except (OSError, ValueError, IndexError):
        return None


def read_proc_ctxt_switches(pid: int) -> tuple[int, int] | None:
    """Read (voluntary, nonvoluntary) context switches from Linux /proc/<pid>/status."""
    status_path = Path(f"/proc/{pid}/status")
    if not status_path.exists():
        return None
    vol = 0
    nonvol = 0
    try:
        for line in status_path.read_text().splitlines():
            if line.startswith("voluntary_ctxt_switches:"):
                vol = int(line.split()[1])
            elif line.startswith("nonvoluntary_ctxt_switches:"):
                nonvol = int(line.split()[1])
        return vol, nonvol
    except (OSError, ValueError, IndexError):
        return None


def read_cgroup_cpu_stat() -> tuple[int, int] | None:
    """Read (nr_throttled, throttled_usec) from cgroup v2 /sys/fs/cgroup/cpu.stat."""
    cg_path = Path("/sys/fs/cgroup/cpu.stat")
    if not cg_path.exists():
        return None
    nr = 0
    usec = 0
    try:
        for line in cg_path.read_text().splitlines():
            if line.startswith("nr_throttled "):
                nr = int(line.split()[1])
            elif line.startswith("throttled_usec "):
                usec = int(line.split()[1])
        return nr, usec
    except (OSError, ValueError, IndexError):
        return None


def clock_ticks_per_sec() -> int:
    try:
        return int(os.sysconf("SC_CLK_TCK"))
    except (AttributeError, ValueError, OSError):
        return 100


class SystemTelemetrySampler:
    """Samples Linux /proc and cgroup telemetry at 1s intervals without blocking requests."""

    def __init__(self, pid: int) -> None:
        self.pid = pid
        self.clk_tck = clock_ticks_per_sec()
        self.samples: dict[int, dict[str, Any]] = {}
        self.peak_rss = read_rss_mib(pid)
        self._prev_host = read_host_cpu_ticks()
        self._prev_proc = read_proc_cpu_ticks(pid)
        self._prev_ctxt = read_proc_ctxt_switches(pid)
        self._prev_cg = read_cgroup_cpu_stat()
        self._prev_wall = time.perf_counter()

    def sample(self, sec: int) -> None:
        now_perf = time.perf_counter()
        dt = max(1e-3, now_perf - self._prev_wall)
        epoch = round(time.time(), 3)
        rss = read_rss_mib(self.pid)
        if rss > self.peak_rss:
            self.peak_rss = rss

        entry: dict[str, Any] = {
            "epochSec": epoch,
            "rssMib": round(rss, 2),
            "serverCpuPct": None,
            "hostBusyPct": None,
            "hostStealPct": None,
            "hostIowaitPct": None,
            "volCtxt": None,
            "nonvolCtxt": None,
            "cgThrottled": None,
            "cgThrottledMs": None,
        }

        cur_host = read_host_cpu_ticks()
        if cur_host and self._prev_host:
            deltas = {k: max(0, cur_host[k] - self._prev_host[k]) for k in cur_host}
            total = sum(deltas.values())
            if total > 0:
                busy = total - deltas["idle"] - deltas["iowait"]
                entry["hostBusyPct"] = round(busy * 100.0 / total, 1)
                entry["hostStealPct"] = round(deltas["steal"] * 100.0 / total, 2)
                entry["hostIowaitPct"] = round(deltas["iowait"] * 100.0 / total, 2)
        self._prev_host = cur_host

        cur_proc = read_proc_cpu_ticks(self.pid)
        if cur_proc is not None and self._prev_proc is not None:
            proc_delta = max(0, cur_proc - self._prev_proc)
            entry["serverCpuPct"] = round((proc_delta / self.clk_tck) / dt * 100.0, 1)
        self._prev_proc = cur_proc

        cur_ctxt = read_proc_ctxt_switches(self.pid)
        if cur_ctxt and self._prev_ctxt:
            entry["volCtxt"] = max(0, cur_ctxt[0] - self._prev_ctxt[0])
            entry["nonvolCtxt"] = max(0, cur_ctxt[1] - self._prev_ctxt[1])
        self._prev_ctxt = cur_ctxt

        cur_cg = read_cgroup_cpu_stat()
        if cur_cg and self._prev_cg:
            entry["cgThrottled"] = max(0, cur_cg[0] - self._prev_cg[0])
            entry["cgThrottledMs"] = round(max(0, cur_cg[1] - self._prev_cg[1]) / 1000.0, 2)
        self._prev_cg = cur_cg

        self._prev_wall = now_perf
        self.samples[sec] = entry


def set_client_affinity(cpus: set[int]) -> set[int] | None:
    """Pin current Python load generator process to `cpus` on Linux if supported."""
    if not hasattr(os, "sched_setaffinity") or not hasattr(os, "sched_getaffinity"):
        return None
    try:
        prev = set(os.sched_getaffinity(0))
        target = cpus & prev
        if not target:
            return None
        os.sched_setaffinity(0, target)
        return prev
    except OSError:
        return None


def restore_client_affinity(prev: set[int] | None) -> None:
    if prev is None or not hasattr(os, "sched_setaffinity"):
        return
    try:
        os.sched_setaffinity(0, prev)
    except OSError:
        pass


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
    if want("skein") or want("skein-rt1") or want("skein-rt2"):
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
                    ["cargo", "build", "--release"], hash_native_dir, "skein_hash Rust FFI (sha2-asm)"
                ) and hash_lib_path.exists()
            if hash_native_ok:
                print(f"[build] skein_hash backend: NATIVE sha2-asm ({hash_lib_path})", flush=True)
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
                "Async Rust FFI, sha2-asm"
                if (hash_native_ok and rt_ok)
                else "Sync Rust FFI, sha2-asm"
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
                    # Leave SKEIN_NATIVE_THREADS unset so libskein_runtime uses its
                    # CPU/cgroup-aware default: max(1, cpus - 1).
                    spec_auto = TargetSpec(
                        id="skein",
                        label=f"Skein (Dart AOT, {backend_tag}, auto)",
                        runtime="Dart AOT",
                        cmd=[str(bin_path)],
                        cwd=d,
                        binary_path=bin_path,
                        env_1c=dict(hash_env),
                        env_2c=dict(hash_env),
                    )
                    test1.append(spec_auto)
                    test2.append(spec_auto)
                if want("skein") or want("skein-rt2"):
                    # Explicit 2-thread override to compare against auto=max(1, cpus - 1) on 2 vCPU.
                    test2.append(
                        TargetSpec(
                            id="skein-rt2",
                            label=f"Skein (Dart AOT, {backend_tag}, 2 threads)",
                            runtime="Dart AOT",
                            cmd=[str(bin_path)],
                            cwd=d,
                            binary_path=bin_path,
                            env_1c={"SKEIN_NATIVE_THREADS": "1", **hash_env},
                            env_2c={"SKEIN_NATIVE_THREADS": "2", **hash_env},
                        )
                    )
                if want("skein-rt1"):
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
                    label="Axum (Rust, sha2-asm)",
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
    start_at = time.perf_counter()
    stop_at = start_at + total_sec
    run_start_epoch = round(time.time(), 3)

    lock = threading.Lock()
    buckets: dict[int, list[float]] = {s: [] for s in range(total_sec)}
    bucket_errors: dict[int, int] = {s: 0 for s in range(total_sec)}
    sampler = SystemTelemetrySampler(pid)

    def telemetry_loop() -> None:
        for s in range(total_sec):
            target = start_at + s + 1.0
            sleep_for = target - time.perf_counter()
            if sleep_for > 0:
                time.sleep(sleep_for)
            sampler.sample(s)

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

    tel_t = threading.Thread(target=telemetry_loop, daemon=True)
    tel_t.start()
    threads = [threading.Thread(target=worker, args=(idx,)) for idx in range(concurrency)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    tel_t.join(timeout=2.0)

    ramp_lats: list[float] = []
    steady_lats: list[float] = []
    ramp_errs = 0
    steady_errs = 0
    per_second: list[dict[str, Any]] = []

    for s in range(total_sec):
        lats = buckets[s]
        errs = bucket_errors[s]
        tel = sampler.samples.get(s, {"epochSec": round(run_start_epoch + s + 1.0, 3)})
        per_second.append(
            {
                "sec": s,
                "rps": len(lats),
                "errors": errs,
                "p50Ms": round(percentile(lats, 0.50), 3),
                "p95Ms": round(percentile(lats, 0.95), 3),
                "p99Ms": round(percentile(lats, 0.99), 3),
                **tel,
            }
        )
        if s < ramp_sec:
            ramp_lats.extend(lats)
            ramp_errs += errs
        else:
            steady_lats.extend(lats)
            steady_errs += errs

    return {
        "startEpochSec": run_start_epoch,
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
        "peakRssMib": round(sampler.peak_rss, 2),
        "perSecond": per_second,
    }


def run_test2_once(
    port: int, pid: int, duration_sec: int, hash_concurrency: int, probe_interval_ms: int
) -> dict[str, Any]:
    start_at = time.perf_counter()
    stop_at = start_at + duration_sec
    run_start_epoch = round(time.time(), 3)
    lock = threading.Lock()
    hash_lats: list[float] = []
    hash_errors = 0
    probe_lats: list[float] = []
    probe_errors = 0
    hash_buckets: dict[int, int] = {s: 0 for s in range(duration_sec)}
    probe_buckets: dict[int, list[float]] = {s: [] for s in range(duration_sec)}
    sampler = SystemTelemetrySampler(pid)

    def telemetry_loop() -> None:
        for s in range(duration_sec):
            target = start_at + s + 1.0
            sleep_for = target - time.perf_counter()
            if sleep_for > 0:
                time.sleep(sleep_for)
            sampler.sample(s)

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
            sec = min(duration_sec - 1, max(0, int(t0 - start_at)))
            with lock:
                if ok:
                    hash_lats.append(lat_ms)
                    hash_buckets[sec] += 1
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
            sec = min(duration_sec - 1, max(0, int(t0 - start_at)))
            with lock:
                if ok:
                    probe_lats.append(lat_ms)
                    probe_buckets[sec].append(lat_ms)
                else:
                    probe_errors += 1
            elapsed = time.perf_counter() - t0
            if elapsed < interval:
                time.sleep(interval - elapsed)

    tel_t = threading.Thread(target=telemetry_loop, daemon=True)
    probe_t = threading.Thread(target=health_probe)
    hash_ts = [threading.Thread(target=hash_worker) for _ in range(hash_concurrency)]

    tel_t.start()
    probe_t.start()
    for t in hash_ts:
        t.start()
    for t in hash_ts:
        t.join()
    probe_t.join()
    tel_t.join(timeout=2.0)

    per_second: list[dict[str, Any]] = []
    for s in range(duration_sec):
        p_lats = probe_buckets[s]
        tel = sampler.samples.get(s, {"epochSec": round(run_start_epoch + s + 1.0, 3)})
        per_second.append(
            {
                "sec": s,
                "hashRps": hash_buckets[s],
                "healthzP95Ms": round(percentile(p_lats, 0.95), 3),
                **tel,
            }
        )

    return {
        "startEpochSec": run_start_epoch,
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
        "peakRssMib": round(sampler.peak_rss, 2),
        "perSecond": per_second,
    }


def med(items: list[float]) -> float:
    return round(float(statistics.median(items)), 2) if items else 0.0


def opt_med(rows: list[dict[str, Any]], key: str) -> float | None:
    vals = [float(r[key]) for r in rows if r.get(key) is not None]
    return round(float(statistics.median(vals)), 2) if vals else None


def find_dip_clusters(secs: list[int]) -> list[list[int]]:
    if not secs:
        return []
    ordered = sorted(secs)
    clusters: list[list[int]] = [[ordered[0]]]
    for s in ordered[1:]:
        if s <= clusters[-1][-1] + 1:
            clusters[-1].append(s)
        else:
            clusters.append([s])
    return clusters


def analyze_dips(test1_results: list[dict[str, Any]], ramp_sec: int) -> list[dict[str, Any]]:
    """Detect steady-state RPS dips (<85% of median) and classify likely root causes."""
    diagnostics: list[dict[str, Any]] = []
    for row in test1_results:
        for run_idx, run in enumerate(row.get("runs", [])):
            steady = [p for p in run.get("perSecond", []) if p["sec"] >= ramp_sec]
            if not steady:
                continue
            med_rps = float(statistics.median([p["rps"] for p in steady]))
            if med_rps <= 0:
                continue
            threshold = med_rps * 0.85
            normal = [p for p in steady if p["rps"] >= threshold]
            dips = [p for p in steady if p["rps"] < threshold]
            if not dips:
                diagnostics.append(
                    {
                        "id": row["id"],
                        "label": row["label"],
                        "run": run_idx + 1,
                        "steadyMedianRps": round(med_rps, 1),
                        "dipSeconds": [],
                        "dipClusters": [],
                        "estPeriodSec": None,
                        "diagnosis": "stable",
                        "normal": {
                            "rps": opt_med(normal, "rps"),
                            "p50Ms": opt_med(normal, "p50Ms"),
                            "p99Ms": opt_med(normal, "p99Ms"),
                            "serverCpuPct": opt_med(normal, "serverCpuPct"),
                            "hostBusyPct": opt_med(normal, "hostBusyPct"),
                            "hostStealPct": opt_med(normal, "hostStealPct"),
                            "nonvolCtxt": opt_med(normal, "nonvolCtxt"),
                            "cgThrottledMs": opt_med(normal, "cgThrottledMs"),
                        },
                        "dip": None,
                    }
                )
                continue

            clusters = find_dip_clusters([p["sec"] for p in dips])
            starts = [c[0] for c in clusters]
            gaps = [starts[i + 1] - starts[i] for i in range(len(starts) - 1)]
            est_period = round(float(statistics.median(gaps)), 1) if gaps else None

            n_stats = {
                "rps": opt_med(normal, "rps"),
                "p50Ms": opt_med(normal, "p50Ms"),
                "p99Ms": opt_med(normal, "p99Ms"),
                "serverCpuPct": opt_med(normal, "serverCpuPct"),
                "hostBusyPct": opt_med(normal, "hostBusyPct"),
                "hostStealPct": opt_med(normal, "hostStealPct"),
                "nonvolCtxt": opt_med(normal, "nonvolCtxt"),
                "cgThrottledMs": opt_med(normal, "cgThrottledMs"),
            }
            d_stats = {
                "rps": opt_med(dips, "rps"),
                "p50Ms": opt_med(dips, "p50Ms"),
                "p99Ms": opt_med(dips, "p99Ms"),
                "serverCpuPct": opt_med(dips, "serverCpuPct"),
                "hostBusyPct": opt_med(dips, "hostBusyPct"),
                "hostStealPct": opt_med(dips, "hostStealPct"),
                "nonvolCtxt": opt_med(dips, "nonvolCtxt"),
                "cgThrottledMs": opt_med(dips, "cgThrottledMs"),
            }

            diagnosis = "mixed_or_unknown"
            if d_stats["cgThrottledMs"] is not None and d_stats["cgThrottledMs"] >= 20.0:
                diagnosis = "cgroup_cpu_throttle"
            elif (
                d_stats["hostStealPct"] is not None
                and n_stats["hostStealPct"] is not None
                and d_stats["hostStealPct"] >= n_stats["hostStealPct"] + 3.0
            ):
                diagnosis = "hypervisor_cpu_steal"
            elif (
                d_stats["p99Ms"] is not None
                and n_stats["p99Ms"] is not None
                and d_stats["p50Ms"] is not None
                and n_stats["p50Ms"] is not None
                and n_stats["p99Ms"] > 0
                and n_stats["p50Ms"] > 0
                and d_stats["p99Ms"] >= n_stats["p99Ms"] * 2.5
                and d_stats["p50Ms"] < n_stats["p50Ms"] * 1.2
            ):
                diagnosis = "gc_or_tail_pause"
            elif (
                d_stats["p50Ms"] is not None
                and n_stats["p50Ms"] is not None
                and n_stats["p50Ms"] > 0
                and d_stats["p50Ms"] >= n_stats["p50Ms"] * 1.25
            ):
                diagnosis = "uniform_cpu_slowdown"

            diagnostics.append(
                {
                    "id": row["id"],
                    "label": row["label"],
                    "run": run_idx + 1,
                    "steadyMedianRps": round(med_rps, 1),
                    "dipSeconds": [p["sec"] for p in dips],
                    "dipClusters": clusters,
                    "estPeriodSec": est_period,
                    "diagnosis": diagnosis,
                    "normal": n_stats,
                    "dip": d_stats,
                }
            )
    return diagnostics


def fmt_opt(val: float | None, suffix: str = "") -> str:
    return f"{val:.1f}{suffix}" if val is not None else "n/a"


def generate_report(data: dict[str, Any]) -> str:
    meta = data["meta"]
    lines = [
        "# Cross-Framework Benchmark Report",
        "",
        f"- **Date:** {meta['timestamp']}",
        f"- **Platform:** `{meta['system']} {meta['release']} ({meta['machine']})`",
        f"- **Logical CPUs:** `{meta['cpuCount']}` | **Server Pinning (`taskset`):** `{meta['tasksetActive']}` | **Client Pinning:** `{meta.get('clientPinning', 'none')}`",
        f"- **Runs per target:** `{meta['runs']}` (reporting median)",
        f"- **Test 1 (1 vCPU):** Ramp-up `{meta['test1RampSec']}s` + Steady-state `{meta['test1SteadySec']}s`, concurrency `{meta['test1Concurrency']}`",
        f"- **Test 2 (2 vCPU):** Duration `{meta['test2DurationSec']}s`, hash concurrency `{meta['test2HashConcurrency']}`, `/healthz` interval `{meta['probeIntervalMs']}ms`, PBKDF2-HMAC-SHA256 `20,000` iters (`sha2` with `asm` enabled for Rust crates)",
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

    diagnostics = data.get("diagnostics", [])
    if diagnostics:
        lines.extend(
            [
                "",
                "## Dip & Root-Cause Analysis (Test 1 Steady-State `< 85%` Median RPS)",
                "",
                "| Target | Run | Dip Seconds | Est. Period (s) | Normal → Dip RPS | Normal → Dip p50 (ms) | Normal → Dip p99 (ms) | Steal % (N→D) | Server CPU % (N→D) | Cgroup Throttle ms (N→D) | Nonvol Ctxt (N→D) | Diagnosis |",
                "| --- | ---: | --- | ---: | --- | --- | --- | --- | --- | --- | --- | --- |",
            ]
        )
        for d in diagnostics:
            n = d["normal"]
            dp = d["dip"]
            if not dp:
                lines.append(
                    f"| {d['id']} | {d['run']} | none | - | {fmt_opt(n['rps'])} | {fmt_opt(n['p50Ms'])} | {fmt_opt(n['p99Ms'])} | "
                    f"{fmt_opt(n['hostStealPct'])} | {fmt_opt(n['serverCpuPct'])} | {fmt_opt(n['cgThrottledMs'])} | {fmt_opt(n['nonvolCtxt'])} | `{d['diagnosis']}` |"
                )
            else:
                dip_sec_str = ",".join(str(s) for s in d["dipSeconds"][:12]) + ("…" if len(d["dipSeconds"]) > 12 else "")
                period_str = f"{d['estPeriodSec']:.1f}" if d["estPeriodSec"] is not None else "-"
                lines.append(
                    f"| {d['id']} | {d['run']} | `{dip_sec_str}` | {period_str} | "
                    f"{fmt_opt(n['rps'])}→{fmt_opt(dp['rps'])} | "
                    f"{fmt_opt(n['p50Ms'])}→{fmt_opt(dp['p50Ms'])} | "
                    f"{fmt_opt(n['p99Ms'])}→{fmt_opt(dp['p99Ms'])} | "
                    f"{fmt_opt(n['hostStealPct'])}→{fmt_opt(dp['hostStealPct'])} | "
                    f"{fmt_opt(n['serverCpuPct'])}→{fmt_opt(dp['serverCpuPct'])} | "
                    f"{fmt_opt(n['cgThrottledMs'])}→{fmt_opt(dp['cgThrottledMs'])} | "
                    f"{fmt_opt(n['nonvolCtxt'])}→{fmt_opt(dp['nonvolCtxt'])} | `{d['diagnosis']}` |"
                )

    lines.extend(
        [
            "",
            "## Notes",
            "",
            "- All servers enforce identical behavior: routing with path/query params, bounded 1 MiB body limit, strict JSON validation, security headers (`x-content-type-options`, `x-frame-options`, `referrer-policy`), masked error responses, and disabled access logging.",
            "- On Linux with `taskset`, Test 1 pins the server to CPU `0` (and pins the Python load generator to CPU `1` when `>= 2` CPUs exist to avoid client/server contention). Test 2 pins the server to CPUs `0,1`.",
            "- `skein` leaves `SKEIN_NATIVE_THREADS` unset to test the CPU/cgroup-aware default `max(1, cpus - 1)` in `libskein_runtime`. `skein-rt2` explicitly overrides `SKEIN_NATIVE_THREADS=2` in Test 2 to compare against reserving 1 CPU for the Dart event loop.",
            "- Both `skein_hash/native` and `benchmarks/servers/rust_axum` enable `sha2 = { version = \"0.10\", features = [\"asm\"] }` for hardware-accelerated SHA-256.",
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
    cpu_count = os.cpu_count() or 1
    taskset_active = bool(shutil.which("taskset") and platform.system() == "Linux")
    client_pinning = "none"

    test1_results: list[dict[str, Any]] = []
    if not args.skip_test1:
        prev_aff = None
        if platform.system() == "Linux" and cpu_count >= 2:
            prev_aff = set_client_affinity({1})
            if prev_aff is not None:
                client_pinning = "cpu=1 (server=cpu=0)"
                print("[pin] Test 1 client pinned to CPU 1 (server on CPU 0)", flush=True)
        try:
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
        finally:
            restore_client_affinity(prev_aff)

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

    diagnostics = analyze_dips(test1_results, args.test1_ramp)
    payload = {
        "meta": {
            "timestamp": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
            "system": platform.system(),
            "release": platform.release(),
            "machine": platform.machine(),
            "cpuCount": cpu_count,
            "tasksetActive": taskset_active,
            "clientPinning": client_pinning,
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
        "diagnostics": diagnostics,
    }

    json_path = RESULTS_DIR / "results.json"
    md_path = RESULTS_DIR / "REPORT.md"
    json_path.write_text(json.dumps(payload, indent=2) + "\n")
    md_path.write_text(generate_report(payload))
    print(f"\nSaved:\n  - {json_path}\n  - {md_path}", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
