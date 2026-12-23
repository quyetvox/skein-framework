use std::ffi::c_void;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::slice;

use pbkdf2::pbkdf2_hmac;
use sha2::{Digest, Sha256};

const ABI_VERSION: u32 = 1;

const STATUS_OK: i32 = 0;
const STATUS_ERR_INVALID_PARAMS: i32 = 1;
const STATUS_ERR_PANIC: i32 = 2;

pub type SkeinJobFn = extern "C" fn(ctx: *mut c_void, status: i32);
pub type SkeinRtSubmitFn = unsafe extern "C" fn(
    job_fn: Option<SkeinJobFn>,
    ctx: *mut c_void,
    deadline_ms: u64,
) -> i32;
pub type SkeinHashCallbackFn = extern "C" fn(handle: u64, status: i32);

struct Pbkdf2JobCtx {
    password: Vec<u8>,
    salt: Vec<u8>,
    iterations: u32,
    out_ptr: *mut u8,
    out_len: usize,
    handle: u64,
    callback: SkeinHashCallbackFn,
}

// SAFETY: `out_ptr` is owned by the Dart caller and guaranteed alive until
// `callback(handle, status)` is invoked and completes on the Dart isolate.
unsafe impl Send for Pbkdf2JobCtx {}

extern "C" fn pbkdf2_job_entry(ctx: *mut c_void, rt_status: i32) {
    if ctx.is_null() {
        return;
    }
    let job = unsafe { Box::from_raw(ctx as *mut Pbkdf2JobCtx) };
    let final_status = if rt_status != STATUS_OK {
        rt_status
    } else {
        catch_unwind(AssertUnwindSafe(|| {
            let out = unsafe { slice::from_raw_parts_mut(job.out_ptr, job.out_len) };
            pbkdf2_hmac::<Sha256>(&job.password, &job.salt, job.iterations, out);
            STATUS_OK
        }))
        .unwrap_or(STATUS_ERR_PANIC)
    };
    (job.callback)(job.handle, final_status);
}

#[no_mangle]
pub extern "C" fn skein_hash_abi_version() -> u32 {
    ABI_VERSION
}

/// Computes SHA-256 digest of `[in_ptr; in_len]` and writes 32 bytes to `out_ptr`.
///
/// # Safety
/// - If `in_len > 0`, `in_ptr` must be valid for reads of `in_len` bytes.
/// - `out_ptr` must be valid for writes of 32 bytes.
#[no_mangle]
pub unsafe extern "C" fn skein_hash_sha256(
    in_ptr: *const u8,
    in_len: usize,
    out_ptr: *mut u8,
) -> i32 {
    if out_ptr.is_null() || (in_len > 0 && in_ptr.is_null()) {
        return STATUS_ERR_INVALID_PARAMS;
    }

    let result = catch_unwind(AssertUnwindSafe(|| {
        let input = if in_len == 0 {
            &[]
        } else {
            slice::from_raw_parts(in_ptr, in_len)
        };
        let digest = Sha256::digest(input);
        let out = slice::from_raw_parts_mut(out_ptr, 32);
        out.copy_from_slice(&digest);
        STATUS_OK
    }));

    result.unwrap_or(STATUS_ERR_PANIC)
}

/// Computes PBKDF2-HMAC-SHA256 and writes `out_len` bytes into `out_ptr`.
///
/// # Safety
/// - If `pw_len > 0`, `pw_ptr` must be valid for reads of `pw_len` bytes.
/// - If `salt_len > 0`, `salt_ptr` must be valid for reads of `salt_len` bytes.
/// - `out_ptr` must be valid for writes of `out_len` bytes.
#[no_mangle]
pub unsafe extern "C" fn skein_hash_pbkdf2_sha256(
    pw_ptr: *const u8,
    pw_len: usize,
    salt_ptr: *const u8,
    salt_len: usize,
    iterations: u32,
    out_ptr: *mut u8,
    out_len: usize,
) -> i32 {
    if out_ptr.is_null()
        || out_len == 0
        || iterations == 0
        || (pw_len > 0 && pw_ptr.is_null())
        || (salt_len > 0 && salt_ptr.is_null())
    {
        return STATUS_ERR_INVALID_PARAMS;
    }

    let result = catch_unwind(AssertUnwindSafe(|| {
        let password = if pw_len == 0 {
            &[]
        } else {
            slice::from_raw_parts(pw_ptr, pw_len)
        };
        let salt = if salt_len == 0 {
            &[]
        } else {
            slice::from_raw_parts(salt_ptr, salt_len)
        };
        let out = slice::from_raw_parts_mut(out_ptr, out_len);
        pbkdf2_hmac::<Sha256>(password, salt, iterations, out);
        STATUS_OK
    }));

    result.unwrap_or(STATUS_ERR_PANIC)
}

/// Submits PBKDF2-HMAC-SHA256 to the shared `libskein_runtime` thread pool.
///
/// Copies `pw_ptr` and `salt_ptr` before returning so the caller may free them
/// immediately. `out_ptr` must remain valid until `callback(handle, status)`
/// runs (unless this function returns non-zero synchronously, in which case
/// `callback` is NOT invoked and the caller must free `out_ptr`).
#[no_mangle]
pub unsafe extern "C" fn skein_hash_pbkdf2_sha256_async(
    submit_fn: Option<SkeinRtSubmitFn>,
    pw_ptr: *const u8,
    pw_len: usize,
    salt_ptr: *const u8,
    salt_len: usize,
    iterations: u32,
    out_ptr: *mut u8,
    out_len: usize,
    deadline_ms: u64,
    handle: u64,
    callback: Option<SkeinHashCallbackFn>,
) -> i32 {
    let (Some(submit), Some(cb)) = (submit_fn, callback) else {
        return STATUS_ERR_INVALID_PARAMS;
    };
    if out_ptr.is_null()
        || out_len == 0
        || iterations == 0
        || (pw_len > 0 && pw_ptr.is_null())
        || (salt_len > 0 && salt_ptr.is_null())
    {
        return STATUS_ERR_INVALID_PARAMS;
    }

    let result = catch_unwind(AssertUnwindSafe(|| {
        let password = if pw_len == 0 {
            Vec::new()
        } else {
            slice::from_raw_parts(pw_ptr, pw_len).to_vec()
        };
        let salt = if salt_len == 0 {
            Vec::new()
        } else {
            slice::from_raw_parts(salt_ptr, salt_len).to_vec()
        };
        let ctx = Box::new(Pbkdf2JobCtx {
            password,
            salt,
            iterations,
            out_ptr,
            out_len,
            handle,
            callback: cb,
        });
        let raw_ctx = Box::into_raw(ctx);
        let status = submit(Some(pbkdf2_job_entry), raw_ctx as *mut c_void, deadline_ms);
        if status != STATUS_OK {
            // Runtime rejected synchronously; reclaim and drop ctx immediately.
            drop(Box::from_raw(raw_ctx));
        }
        status
    }));

    result.unwrap_or(STATUS_ERR_PANIC)
}
