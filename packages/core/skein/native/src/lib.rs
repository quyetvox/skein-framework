use std::collections::VecDeque;
use std::env;
use std::ffi::c_void;
use std::fs;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::{Arc, Condvar, Mutex};
use std::thread::{self, JoinHandle};
use std::time::{SystemTime, UNIX_EPOCH};

pub const ABI_VERSION: u32 = 1;

pub const STATUS_OK: i32 = 0;
pub const STATUS_ERR_INVALID_PARAMS: i32 = 1;
pub const STATUS_ERR_OVERLOADED: i32 = 2;
pub const STATUS_ERR_TIMEOUT: i32 = 3;
pub const STATUS_ERR_SHUTDOWN: i32 = 4;
pub const STATUS_ERR_PANIC: i32 = 5;

const DEFAULT_MAX_QUEUE: usize = 1024;

pub type SkeinJobFn = extern "C" fn(ctx: *mut c_void, status: i32);
pub type SkeinRtSubmitFn = unsafe extern "C" fn(
    job_fn: Option<SkeinJobFn>,
    ctx: *mut c_void,
    deadline_ms: u64,
) -> i32;

mod hash_ops;
mod json_ops;
pub use hash_ops::*;
pub use json_ops::*;

struct Job {
    func: SkeinJobFn,
    ctx: *mut c_void,
    deadline_ms: u64,
}

// SAFETY: Ownership of `ctx` is transferred across threads by the C ABI contract
// of `skein_rt_submit`; the plugin must ensure `ctx` is safe to send to a worker thread.
unsafe impl Send for Job {}

struct QueueState {
    jobs: VecDeque<Job>,
    shutting_down: bool,
    drain: bool,
}

struct RuntimeInner {
    state: Mutex<QueueState>,
    condvar: Condvar,
    max_queue: usize,
    thread_count: usize,
    threads: Mutex<Vec<JoinHandle<()>>>,
}

struct GlobalRuntime {
    inner: Option<Arc<RuntimeInner>>,
    ref_count: usize,
}

static GLOBAL_RT: Mutex<GlobalRuntime> = Mutex::new(GlobalRuntime {
    inner: None,
    ref_count: 0,
});

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

/// Parses cgroup v2 `cpu.max` content (`"<quota> <period>"`).
/// Returns `None` for `"max"` or malformed values.
pub fn parse_cgroup_v2_cpu_max(content: &str) -> Option<usize> {
    let mut parts = content.split_whitespace();
    let quota_str = parts.next()?;
    let period_str = parts.next()?;
    if quota_str == "max" {
        return None;
    }
    let quota: u64 = quota_str.parse().ok()?;
    let period: u64 = period_str.parse().ok()?;
    if quota == 0 || period == 0 {
        return None;
    }
    let cpus = (quota.saturating_add(period - 1)) / period;
    Some((cpus as usize).max(1))
}

/// Parses cgroup v1 `cpu.cfs_quota_us` and `cpu.cfs_period_us` values.
/// Returns `None` when quota is unlimited (`<= 0`) or values are malformed.
pub fn parse_cgroup_v1_quota(quota_str: &str, period_str: &str) -> Option<usize> {
    let quota: i64 = quota_str.trim().parse().ok()?;
    let period: i64 = period_str.trim().parse().ok()?;
    if quota <= 0 || period <= 0 {
        return None;
    }
    let q = quota as u64;
    let p = period as u64;
    let cpus = (q.saturating_add(p - 1)) / p;
    Some((cpus as usize).max(1))
}

/// Reserves one CPU for the Dart HTTP event loop when auto-sizing:
/// `max(1, cpus - 1)`.
pub fn auto_threads_for_cpus(cpus: usize) -> usize {
    cpus.saturating_sub(1).max(1)
}

/// Detects the effective CPU thread count for the shared native pool:
/// 1. Explicit `override_threads > 0`
/// 2. `SKEIN_NATIVE_THREADS` env var (`>= 1`)
/// 3. cgroup v2 `/sys/fs/cgroup/cpu.max` (`max(1, cpus - 1)`)
/// 4. cgroup v1 `/sys/fs/cgroup/cpu/cpu.cfs_quota_us` + `cpu.cfs_period_us` (`max(1, cpus - 1)`)
/// 5. `std::thread::available_parallelism()` (`max(1, cpus - 1)`)
/// Always returns at least `1`.
pub fn detect_thread_count(override_threads: u32) -> usize {
    if override_threads > 0 {
        return override_threads as usize;
    }
    if let Ok(raw) = env::var("SKEIN_NATIVE_THREADS") {
        if let Ok(parsed) = raw.trim().parse::<usize>() {
            if parsed >= 1 {
                return parsed;
            }
        }
    }
    if let Ok(content) = fs::read_to_string("/sys/fs/cgroup/cpu.max") {
        if let Some(cpus) = parse_cgroup_v2_cpu_max(&content) {
            return auto_threads_for_cpus(cpus);
        }
    }
    if let (Ok(quota), Ok(period)) = (
        fs::read_to_string("/sys/fs/cgroup/cpu/cpu.cfs_quota_us"),
        fs::read_to_string("/sys/fs/cgroup/cpu/cpu.cfs_period_us"),
    ) {
        if let Some(cpus) = parse_cgroup_v1_quota(&quota, &period) {
            return auto_threads_for_cpus(cpus);
        }
    }
    let cpus = thread::available_parallelism()
        .map(|n| n.get())
        .unwrap_or(1);
    auto_threads_for_cpus(cpus)
}

fn run_job(job: Job, status: i32) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        (job.func)(job.ctx, status);
    }));
}

fn worker_loop(inner: Arc<RuntimeInner>) {
    loop {
        let next = {
            let mut state = match inner.state.lock() {
                Ok(guard) => guard,
                Err(poisoned) => poisoned.into_inner(),
            };
            while state.jobs.is_empty() && !state.shutting_down {
                state = match inner.condvar.wait(state) {
                    Ok(guard) => guard,
                    Err(poisoned) => poisoned.into_inner(),
                };
            }
            if let Some(job) = state.jobs.pop_front() {
                let status = if state.shutting_down && !state.drain {
                    STATUS_ERR_SHUTDOWN
                } else if job.deadline_ms > 0 && now_ms() >= job.deadline_ms {
                    STATUS_ERR_TIMEOUT
                } else {
                    STATUS_OK
                };
                Some((job, status))
            } else {
                // Queue is empty and shutting_down is true.
                None
            }
        };

        match next {
            Some((job, status)) => run_job(job, status),
            None => break,
        }
    }
}

fn create_runtime(max_queue: usize, threads_override: u32) -> Arc<RuntimeInner> {
    let effective_max_queue = if max_queue == 0 {
        DEFAULT_MAX_QUEUE
    } else {
        max_queue
    };
    let thread_count = detect_thread_count(threads_override);
    let inner = Arc::new(RuntimeInner {
        state: Mutex::new(QueueState {
            jobs: VecDeque::with_capacity(effective_max_queue.min(1024)),
            shutting_down: false,
            drain: true,
        }),
        condvar: Condvar::new(),
        max_queue: effective_max_queue,
        thread_count,
        threads: Mutex::new(Vec::with_capacity(thread_count)),
    });

    let mut handles = Vec::with_capacity(thread_count);
    for idx in 0..thread_count {
        let worker_inner = Arc::clone(&inner);
        let builder = thread::Builder::new().name(format!("skein-rt-{idx}"));
        let handle = builder
            .spawn(move || worker_loop(worker_inner))
            .expect("failed to spawn skein runtime worker thread");
        handles.push(handle);
    }

    if let Ok(mut guard) = inner.threads.lock() {
        *guard = handles;
    }

    inner
}

#[no_mangle]
pub extern "C" fn skein_rt_abi_version() -> u32 {
    ABI_VERSION
}

/// Initializes the shared native runtime thread pool (reference-counted, idempotent).
///
/// If `max_queue == 0`, defaults to 1024.
/// If `threads_override == 0`, auto-detects from `SKEIN_NATIVE_THREADS`, cgroup limits,
/// or `available_parallelism()`.
#[no_mangle]
pub extern "C" fn skein_rt_init(max_queue: usize, threads_override: u32) -> i32 {
    let result = catch_unwind(AssertUnwindSafe(|| {
        let mut global = match GLOBAL_RT.lock() {
            Ok(guard) => guard,
            Err(poisoned) => poisoned.into_inner(),
        };
        if global.inner.is_none() {
            global.inner = Some(create_runtime(max_queue, threads_override));
        }
        global.ref_count = global.ref_count.saturating_add(1);
        STATUS_OK
    }));
    result.unwrap_or(STATUS_ERR_PANIC)
}

/// Submits a job to the shared native runtime queue.
///
/// - `deadline_ms`: Unix epoch milliseconds, or `0` for no deadline.
/// - Returns `STATUS_OK` when enqueued; the runtime takes ownership of `ctx` and
///   guarantees `job_fn(ctx, status)` will be called exactly once.
/// - Returns a non-zero status on rejection; `job_fn` is NOT called and the caller
///   retains ownership of `ctx` to free it immediately.
#[no_mangle]
pub extern "C" fn skein_rt_submit(
    job_fn: Option<SkeinJobFn>,
    ctx: *mut c_void,
    deadline_ms: u64,
) -> i32 {
    let Some(func) = job_fn else {
        return STATUS_ERR_INVALID_PARAMS;
    };
    if deadline_ms > 0 && now_ms() >= deadline_ms {
        return STATUS_ERR_TIMEOUT;
    }

    let result = catch_unwind(AssertUnwindSafe(|| {
        let rt = {
            let global = match GLOBAL_RT.lock() {
                Ok(guard) => guard,
                Err(poisoned) => poisoned.into_inner(),
            };
            global.inner.clone()
        };
        let Some(inner) = rt else {
            return STATUS_ERR_SHUTDOWN;
        };

        let mut state = match inner.state.lock() {
            Ok(guard) => guard,
            Err(poisoned) => poisoned.into_inner(),
        };
        if state.shutting_down {
            return STATUS_ERR_SHUTDOWN;
        }
        if state.jobs.len() >= inner.max_queue {
            return STATUS_ERR_OVERLOADED;
        }
        state.jobs.push_back(Job {
            func,
            ctx,
            deadline_ms,
        });
        inner.condvar.notify_one();
        STATUS_OK
    }));
    result.unwrap_or(STATUS_ERR_PANIC)
}

/// Returns the active pool thread count, or `0` if not initialized.
#[no_mangle]
pub extern "C" fn skein_rt_thread_count() -> u32 {
    let global = match GLOBAL_RT.lock() {
        Ok(guard) => guard,
        Err(poisoned) => poisoned.into_inner(),
    };
    global
        .inner
        .as_ref()
        .map(|rt| rt.thread_count as u32)
        .unwrap_or(0)
}

/// Returns the current number of queued jobs waiting to start.
#[no_mangle]
pub extern "C" fn skein_rt_queue_depth() -> usize {
    let rt = {
        let global = match GLOBAL_RT.lock() {
            Ok(guard) => guard,
            Err(poisoned) => poisoned.into_inner(),
        };
        global.inner.clone()
    };
    let Some(inner) = rt else {
        return 0;
    };
    let state = match inner.state.lock() {
        Ok(guard) => guard,
        Err(poisoned) => poisoned.into_inner(),
    };
    state.jobs.len()
}

/// Decrements the runtime reference count. When it reaches 0, stops accepting
/// new jobs, optionally drains queued jobs (`drain != 0`), and joins all worker threads.
#[no_mangle]
pub extern "C" fn skein_rt_shutdown(drain: u8) -> i32 {
    let result = catch_unwind(AssertUnwindSafe(|| {
        let rt_to_stop = {
            let mut global = match GLOBAL_RT.lock() {
                Ok(guard) => guard,
                Err(poisoned) => poisoned.into_inner(),
            };
            if global.ref_count == 0 {
                return STATUS_OK;
            }
            global.ref_count -= 1;
            if global.ref_count == 0 {
                global.inner.take()
            } else {
                None
            }
        };

        if let Some(inner) = rt_to_stop {
            {
                let mut state = match inner.state.lock() {
                    Ok(guard) => guard,
                    Err(poisoned) => poisoned.into_inner(),
                };
                state.shutting_down = true;
                state.drain = drain != 0;
                inner.condvar.notify_all();
            }

            let handles = {
                let mut guard = match inner.threads.lock() {
                    Ok(guard) => guard,
                    Err(poisoned) => poisoned.into_inner(),
                };
                std::mem::take(&mut *guard)
            };
            for handle in handles {
                let _ = handle.join();
            }
        }
        STATUS_OK
    }));
    result.unwrap_or(STATUS_ERR_PANIC)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicI32, AtomicUsize, Ordering};
    use std::time::Duration;

    // Serialize global runtime tests since they share GLOBAL_RT.
    static TEST_LOCK: Mutex<()> = Mutex::new(());

    extern "C" fn counting_job(ctx: *mut c_void, status: i32) {
        let counter = unsafe { &*(ctx as *const AtomicUsize) };
        if status == STATUS_OK {
            counter.fetch_add(1, Ordering::SeqCst);
        }
    }

    extern "C" fn status_capture_job(ctx: *mut c_void, status: i32) {
        let target = unsafe { &*(ctx as *const AtomicI32) };
        target.store(status, Ordering::SeqCst);
    }

    extern "C" fn slow_job(ctx: *mut c_void, _status: i32) {
        let counter = unsafe { &*(ctx as *const AtomicUsize) };
        thread::sleep(Duration::from_millis(40));
        counter.fetch_add(1, Ordering::SeqCst);
    }

    extern "C" fn guarded_panicking_job(ctx: *mut c_void, _status: i32) {
        let counter = unsafe { &*(ctx as *const AtomicUsize) };
        counter.fetch_add(1, Ordering::SeqCst);
        let _ = catch_unwind(AssertUnwindSafe(|| {
            panic!("boom inside plugin");
        }));
    }

    #[test]
    fn cgroup_v2_parsing() {
        assert_eq!(parse_cgroup_v2_cpu_max("max 100000\n"), None);
        assert_eq!(parse_cgroup_v2_cpu_max("100000 100000\n"), Some(1));
        assert_eq!(parse_cgroup_v2_cpu_max("200000 100000\n"), Some(2));
        // Fractional quotas round up to at least 1 core.
        assert_eq!(parse_cgroup_v2_cpu_max("50000 100000\n"), Some(1));
        assert_eq!(parse_cgroup_v2_cpu_max("150000 100000\n"), Some(2));
        assert_eq!(parse_cgroup_v2_cpu_max("0 100000"), None);
        assert_eq!(parse_cgroup_v2_cpu_max("100000 0"), None);
        assert_eq!(parse_cgroup_v2_cpu_max("bad"), None);
    }

    #[test]
    fn cgroup_v1_parsing() {
        assert_eq!(parse_cgroup_v1_quota("-1", "100000"), None);
        assert_eq!(parse_cgroup_v1_quota("0", "100000"), None);
        assert_eq!(parse_cgroup_v1_quota("50000", "100000"), Some(1));
        assert_eq!(parse_cgroup_v1_quota("250000", "100000"), Some(3));
        assert_eq!(parse_cgroup_v1_quota("100000", "0"), None);
    }

    #[test]
    fn auto_threads_reserves_one_cpu_for_event_loop() {
        assert_eq!(auto_threads_for_cpus(0), 1);
        assert_eq!(auto_threads_for_cpus(1), 1);
        assert_eq!(auto_threads_for_cpus(2), 1);
        assert_eq!(auto_threads_for_cpus(4), 3);
        assert_eq!(auto_threads_for_cpus(8), 7);
    }

    #[test]
    fn concurrent_jobs_complete_and_drain() {
        let _guard = TEST_LOCK.lock().unwrap();
        assert_eq!(skein_rt_init(64, 2), STATUS_OK);
        assert_eq!(skein_rt_thread_count(), 2);

        let completed = AtomicUsize::new(0);
        let ptr = &completed as *const AtomicUsize as *mut c_void;
        for _ in 0..32 {
            assert_eq!(skein_rt_submit(Some(counting_job), ptr, 0), STATUS_OK);
        }
        assert_eq!(skein_rt_shutdown(1), STATUS_OK);
        assert_eq!(completed.load(Ordering::SeqCst), 32);
        assert_eq!(skein_rt_thread_count(), 0);
    }

    #[test]
    fn bounded_queue_returns_overloaded() {
        let _guard = TEST_LOCK.lock().unwrap();
        assert_eq!(skein_rt_init(2, 1), STATUS_OK);

        let completed = AtomicUsize::new(0);
        let ptr = &completed as *const AtomicUsize as *mut c_void;

        let mut overloaded = 0;
        for _ in 0..20 {
            let st = skein_rt_submit(Some(slow_job), ptr, 0);
            if st == STATUS_ERR_OVERLOADED {
                overloaded += 1;
            } else {
                assert_eq!(st, STATUS_OK);
            }
        }
        assert!(overloaded > 0, "expected bounded queue to reject overflow");
        assert_eq!(skein_rt_shutdown(1), STATUS_OK);
        assert!(completed.load(Ordering::SeqCst) >= 1);
    }

    #[test]
    fn expired_deadline_rejected_and_skipped() {
        let _guard = TEST_LOCK.lock().unwrap();
        assert_eq!(skein_rt_init(8, 1), STATUS_OK);

        // Immediately rejected before enqueue.
        let status = AtomicI32::new(-1);
        let st_ptr = &status as *const AtomicI32 as *mut c_void;
        assert_eq!(
            skein_rt_submit(Some(status_capture_job), st_ptr, 1),
            STATUS_ERR_TIMEOUT
        );

        // Occupy the single worker, then enqueue a job that expires before starting.
        let completed = AtomicUsize::new(0);
        let cnt_ptr = &completed as *const AtomicUsize as *mut c_void;
        assert_eq!(skein_rt_submit(Some(slow_job), cnt_ptr, 0), STATUS_OK);
        let short_deadline = now_ms() + 10;
        assert_eq!(
            skein_rt_submit(Some(status_capture_job), st_ptr, short_deadline),
            STATUS_OK
        );

        assert_eq!(skein_rt_shutdown(1), STATUS_OK);
        assert_eq!(status.load(Ordering::SeqCst), STATUS_ERR_TIMEOUT);
    }

    #[test]
    fn worker_survives_guarded_plugin_panic() {
        let _guard = TEST_LOCK.lock().unwrap();
        assert_eq!(skein_rt_init(8, 1), STATUS_OK);

        let completed = AtomicUsize::new(0);
        let ptr = &completed as *const AtomicUsize as *mut c_void;
        assert_eq!(
            skein_rt_submit(Some(guarded_panicking_job), ptr, 0),
            STATUS_OK
        );
        assert_eq!(skein_rt_submit(Some(counting_job), ptr, 0), STATUS_OK);

        assert_eq!(skein_rt_shutdown(1), STATUS_OK);
        assert_eq!(completed.load(Ordering::SeqCst), 2);
    }

    #[test]
    fn submit_after_shutdown_returns_err() {
        let _guard = TEST_LOCK.lock().unwrap();
        let completed = AtomicUsize::new(0);
        let ptr = &completed as *const AtomicUsize as *mut c_void;
        assert_eq!(
            skein_rt_submit(Some(counting_job), ptr, 0),
            STATUS_ERR_SHUTDOWN
        );
    }
}
