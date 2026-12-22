use std::panic::{catch_unwind, AssertUnwindSafe};
use std::slice;

use pbkdf2::pbkdf2_hmac;
use sha2::{Digest, Sha256};

const ABI_VERSION: u32 = 1;

const STATUS_OK: i32 = 0;
const STATUS_ERR_INVALID_PARAMS: i32 = 1;
const STATUS_ERR_PANIC: i32 = 2;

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
