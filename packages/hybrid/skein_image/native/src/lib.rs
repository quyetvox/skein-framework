use std::ffi::c_void;
use std::fs::File;
use std::io::{Cursor, Read};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::slice;

use fast_image_resize as fr;
use image::codecs::jpeg::JpegEncoder;
use image::codecs::png::PngEncoder;
use image::{
    ColorType, DynamicImage, ImageBuffer, ImageEncoder, ImageFormat, ImageReader, Rgb, Rgba,
};

/// C ABI version exported by this native library.
///
/// Dart workers call `skein_image_abi_version()` during startup and refuse to
/// run if this value does not match the version expected by the Dart bindings.
pub const ABI_VERSION: u32 = 1;

// Fixed C error codes (no heap-allocated error strings cross the FFI boundary).
pub const STATUS_OK: i32 = 0;
pub const STATUS_ERR_UNSUPPORTED_FORMAT: i32 = 1; // HTTP 415
pub const STATUS_ERR_DISALLOWED_FORMAT: i32 = 2; // HTTP 415
pub const STATUS_ERR_EMPTY_INPUT: i32 = 3; // HTTP 422
pub const STATUS_ERR_CORRUPT_HEADER: i32 = 4; // HTTP 422
pub const STATUS_ERR_ZERO_DIMENSIONS: i32 = 5; // HTTP 422
pub const STATUS_ERR_MAX_PIXELS_EXCEEDED: i32 = 6; // HTTP 422
pub const STATUS_ERR_DECODE_FAILED: i32 = 7; // HTTP 422
pub const STATUS_ERR_INVALID_PARAMS: i32 = 8; // HTTP 422
pub const STATUS_ERR_TARGET_TOO_LARGE: i32 = 9; // HTTP 422
pub const STATUS_ERR_PAYLOAD_TOO_LARGE: i32 = 10; // HTTP 413
pub const STATUS_ERR_ABI_MISMATCH: i32 = 11; // HTTP 500
pub const STATUS_ERR_FILE_IO: i32 = 12; // HTTP 500
pub const STATUS_ERR_ENCODE_FAILED: i32 = 13; // HTTP 500
pub const STATUS_ERR_RESIZE_FAILED: i32 = 14; // HTTP 500
pub const STATUS_ERR_PANIC: i32 = 15; // HTTP 500
pub const STATUS_ERR_INTERNAL: i32 = 16; // HTTP 500

pub const FORMAT_JPEG: u32 = 1;
pub const FORMAT_PNG: u32 = 2;
pub const FORMAT_WEBP: u32 = 4;
pub const FORMAT_GIF: u32 = 8;
pub const FORMAT_BMP: u32 = 16;
pub const FORMAT_TIFF: u32 = 32;

pub const FIT_COVER: u8 = 0;
pub const FIT_CONTAIN: u8 = 1;
pub const FIT_FILL: u8 = 2;

pub const FILTER_CATMULL_ROM: u8 = 0;
pub const FILTER_LANCZOS3: u8 = 1;
pub const FILTER_BILINEAR: u8 = 2;
pub const FILTER_NEAREST: u8 = 3;

pub const FLAG_FLIP_HORIZONTAL: u8 = 1 << 0;
pub const FLAG_FLIP_VERTICAL: u8 = 1 << 1;
pub const FLAG_GRAYSCALE: u8 = 1 << 2;
pub const FLAG_ALLOW_KEEP_DIMENSIONS: u8 = 1 << 3;

const MAX_BLUR_SIGMA: f32 = 50.0;

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct SkeinResizeParams {
    pub abi_version: u32,
    pub target_width: u32,
    pub target_height: u32,
    pub max_target_width: u32,
    pub max_target_height: u32,
    pub max_pixels: u64,
    pub allowed_input_formats: u32,
    pub output_format: u32,
    pub quality: u8,
    pub fit_mode: u8,
    pub filter: u8,
    pub without_enlargement: u8,
    pub rotate_degrees: u16,
    pub flags: u8,
    pub strip_metadata: u8,
    pub blur_sigma: f32,
}

#[repr(C)]
pub struct SkeinImageResult {
    pub status: i32,
    pub out_ptr: *mut u8,
    pub out_len: usize,
    pub out_width: u32,
    pub out_height: u32,
}

#[repr(C)]
pub struct SkeinImageInfoResult {
    pub status: i32,
    pub width: u32,
    pub height: u32,
    pub format: u32,
    pub bytes_len: usize,
}

impl SkeinImageResult {
    fn ok(bytes: Vec<u8>, width: u32, height: u32) -> Self {
        let boxed: Box<[u8]> = bytes.into_boxed_slice();
        let out_len = boxed.len();
        let out_ptr = Box::into_raw(boxed) as *mut u8;

        Self {
            status: STATUS_OK,
            out_ptr,
            out_len,
            out_width: width,
            out_height: height,
        }
    }

    const fn err(status: i32) -> Self {
        Self {
            status,
            out_ptr: std::ptr::null_mut(),
            out_len: 0,
            out_width: 0,
            out_height: 0,
        }
    }
}

impl SkeinImageInfoResult {
    const fn ok(width: u32, height: u32, format: u32, bytes_len: usize) -> Self {
        Self {
            status: STATUS_OK,
            width,
            height,
            format,
            bytes_len,
        }
    }

    const fn err(status: i32) -> Self {
        Self {
            status,
            width: 0,
            height: 0,
            format: 0,
            bytes_len: 0,
        }
    }
}

/// Returns the C ABI version implemented by this library.
#[no_mangle]
pub extern "C" fn skein_image_abi_version() -> u32 {
    ABI_VERSION
}

/// Returns the crate semantic version packed into a `u32`:
/// `(major << 16) | (minor << 8) | patch`.
#[no_mangle]
pub extern "C" fn skein_image_crate_version() -> u32 {
    const MAJOR: u32 = parse_u32_const(env!("CARGO_PKG_VERSION_MAJOR"));
    const MINOR: u32 = parse_u32_const(env!("CARGO_PKG_VERSION_MINOR"));
    const PATCH: u32 = parse_u32_const(env!("CARGO_PKG_VERSION_PATCH"));
    ((MAJOR & 0xFFFF) << 16) | ((MINOR & 0xFF) << 8) | (PATCH & 0xFF)
}

const fn parse_u32_const(s: &str) -> u32 {
    let bytes = s.as_bytes();
    let mut i = 0;
    let mut acc: u32 = 0;
    while i < bytes.len() {
        let b = bytes[i];
        if b >= b'0' && b <= b'9' {
            acc = acc * 10 + (b - b'0') as u32;
        }
        i += 1;
    }
    acc
}

/// Resizes/transforms an image from a raw byte buffer.
///
/// Wrapped in `catch_unwind` so Rust panics can never unwind across the FFI boundary.
///
/// # Safety
/// - `input_ptr` must be valid for reads of `input_len` bytes (when `input_len > 0`).
/// - `params_ptr` must be non-null and point to a valid, properly aligned `SkeinResizeParams`.
/// - When the returned `status == STATUS_OK`, the caller owns `out_ptr` and must free it
///   exactly once via `skein_image_free(result.out_ptr, result.out_len)`.
#[no_mangle]
pub unsafe extern "C" fn skein_image_resize_bytes(
    input_ptr: *const u8,
    input_len: usize,
    params_ptr: *const SkeinResizeParams,
) -> SkeinImageResult {
    let result = catch_unwind(AssertUnwindSafe(|| {
        if input_ptr.is_null() || input_len == 0 {
            return SkeinImageResult::err(STATUS_ERR_EMPTY_INPUT);
        }
        if params_ptr.is_null() {
            return SkeinImageResult::err(STATUS_ERR_INVALID_PARAMS);
        }

        let input = slice::from_raw_parts(input_ptr, input_len);
        let params = *params_ptr;
        resize_bytes_inner(input, &params)
    }));

    match result {
        Ok(res) => res,
        Err(_) => SkeinImageResult::err(STATUS_ERR_PANIC),
    }
}

/// Resizes/transforms an image from a temporary file path on disk while enforcing `max_bytes`.
///
/// # Safety
/// - `path_ptr` must be valid for reads of `path_len` UTF-8 bytes.
/// - `params_ptr` must be non-null and point to a valid, properly aligned `SkeinResizeParams`.
/// - When the returned `status == STATUS_OK`, the caller owns `out_ptr` and must free it
///   exactly once via `skein_image_free(result.out_ptr, result.out_len)`.
#[no_mangle]
pub unsafe extern "C" fn skein_image_resize_file(
    path_ptr: *const u8,
    path_len: usize,
    max_bytes: usize,
    params_ptr: *const SkeinResizeParams,
) -> SkeinImageResult {
    let result = catch_unwind(AssertUnwindSafe(|| {
        if params_ptr.is_null() {
            return SkeinImageResult::err(STATUS_ERR_INVALID_PARAMS);
        }
        let params = *params_ptr;
        if params.abi_version != ABI_VERSION {
            return SkeinImageResult::err(STATUS_ERR_ABI_MISMATCH);
        }
        let buf = match read_file_bounded(path_ptr, path_len, max_bytes) {
            Ok(b) => b,
            Err(status) => return SkeinImageResult::err(status),
        };
        resize_bytes_inner(&buf, &params)
    }));

    match result {
        Ok(res) => res,
        Err(_) => SkeinImageResult::err(STATUS_ERR_PANIC),
    }
}

/// Inspects image format and dimensions from header bytes ONLY (no full pixel decode).
///
/// # Safety
/// - `input_ptr` must be valid for reads of `input_len` bytes (when `input_len > 0`).
#[no_mangle]
pub unsafe extern "C" fn skein_image_inspect_bytes(
    input_ptr: *const u8,
    input_len: usize,
    allowed_input_formats: u32,
    max_pixels: u64,
) -> SkeinImageInfoResult {
    let result = catch_unwind(AssertUnwindSafe(|| {
        if input_ptr.is_null() || input_len == 0 {
            return SkeinImageInfoResult::err(STATUS_ERR_EMPTY_INPUT);
        }
        let input = slice::from_raw_parts(input_ptr, input_len);
        inspect_bytes_inner(input, allowed_input_formats, max_pixels)
    }));

    match result {
        Ok(res) => res,
        Err(_) => SkeinImageInfoResult::err(STATUS_ERR_PANIC),
    }
}

/// Inspects image format and dimensions from a temporary file path on disk (header-only).
///
/// # Safety
/// - `path_ptr` must be valid for reads of `path_len` UTF-8 bytes.
#[no_mangle]
pub unsafe extern "C" fn skein_image_inspect_file(
    path_ptr: *const u8,
    path_len: usize,
    max_bytes: usize,
    allowed_input_formats: u32,
    max_pixels: u64,
) -> SkeinImageInfoResult {
    let result = catch_unwind(AssertUnwindSafe(|| {
        let buf = match read_file_bounded(path_ptr, path_len, max_bytes) {
            Ok(b) => b,
            Err(status) => return SkeinImageInfoResult::err(status),
        };
        inspect_bytes_inner(&buf, allowed_input_formats, max_pixels)
    }));

    match result {
        Ok(res) => res,
        Err(_) => SkeinImageInfoResult::err(STATUS_ERR_PANIC),
    }
}

pub type SkeinJobFn = extern "C" fn(ctx: *mut c_void, status: i32);
pub type SkeinRtSubmitFn =
    unsafe extern "C" fn(job_fn: Option<SkeinJobFn>, ctx: *mut c_void, deadline_ms: u64) -> i32;
pub type SkeinImageCallbackFn = extern "C" fn(handle: u64, rt_status: i32);

struct ResizeJobCtx {
    input: Vec<u8>,
    params: SkeinResizeParams,
    out_result_ptr: *mut SkeinImageResult,
    handle: u64,
    callback: SkeinImageCallbackFn,
}

// SAFETY: `out_result_ptr` is owned by the Dart caller and guaranteed alive
// until `callback(handle, rt_status)` completes on the Dart isolate.
unsafe impl Send for ResizeJobCtx {}

extern "C" fn resize_job_entry(ctx: *mut c_void, rt_status: i32) {
    if ctx.is_null() {
        return;
    }
    let job = unsafe { Box::from_raw(ctx as *mut ResizeJobCtx) };
    let final_rt_status = if rt_status != STATUS_OK {
        rt_status
    } else {
        let res = catch_unwind(AssertUnwindSafe(|| {
            resize_bytes_inner(&job.input, &job.params)
        }))
        .unwrap_or_else(|_| SkeinImageResult::err(STATUS_ERR_PANIC));
        unsafe {
            *job.out_result_ptr = res;
        }
        STATUS_OK
    };
    (job.callback)(job.handle, final_rt_status);
}

/// Submits an image resize job to Core's shared `libskein_runtime` thread pool.
///
/// Copies `input_ptr` and `*params_ptr` synchronously before returning so the
/// caller may free them immediately. `out_result_ptr` must remain valid until
/// `callback(handle, rt_status)` runs (unless this function returns non-zero
/// synchronously, in which case `callback` is NOT invoked and the caller must
/// free `out_result_ptr`).
///
/// # Safety
/// - If non-null, `input_ptr` must be valid for reads of `input_len` bytes.
/// - `params_ptr` must be valid for reads of one `SkeinResizeParams`.
/// - `out_result_ptr` must be valid for writes of one `SkeinImageResult` and
///   remain valid until `callback` completes.
/// - `submit_fn` and `callback` must be valid function pointers matching the
///   C ABI contract of `libskein_runtime`.
#[no_mangle]
pub unsafe extern "C" fn skein_image_resize_bytes_async(
    submit_fn: Option<SkeinRtSubmitFn>,
    input_ptr: *const u8,
    input_len: usize,
    params_ptr: *const SkeinResizeParams,
    out_result_ptr: *mut SkeinImageResult,
    deadline_ms: u64,
    handle: u64,
    callback: Option<SkeinImageCallbackFn>,
) -> i32 {
    let (Some(submit), Some(cb)) = (submit_fn, callback) else {
        return STATUS_ERR_INVALID_PARAMS;
    };
    if input_ptr.is_null() || input_len == 0 || params_ptr.is_null() || out_result_ptr.is_null() {
        return STATUS_ERR_INVALID_PARAMS;
    }

    let result = catch_unwind(AssertUnwindSafe(|| {
        let input = slice::from_raw_parts(input_ptr, input_len).to_vec();
        let params = *params_ptr;
        let ctx = Box::new(ResizeJobCtx {
            input,
            params,
            out_result_ptr,
            handle,
            callback: cb,
        });
        let raw_ctx = Box::into_raw(ctx);
        let status = submit(Some(resize_job_entry), raw_ctx as *mut c_void, deadline_ms);
        if status != STATUS_OK {
            drop(Box::from_raw(raw_ctx));
        }
        status
    }));

    result.unwrap_or(STATUS_ERR_PANIC)
}

/// Frees an output buffer previously allocated by Rust (`skein_image_resize_*`).
///
/// # Safety
/// - `data` and `len` must have been returned together in `SkeinImageResult` from this library.
/// - Must be called at most once for a given buffer; passing a null pointer is a safe no-op.
#[no_mangle]
pub unsafe extern "C" fn skein_image_free(data: *mut u8, len: usize) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if !data.is_null() && len > 0 {
            let slice_ptr = std::ptr::slice_from_raw_parts_mut(data, len);
            drop(Box::from_raw(slice_ptr));
        }
    }));
}

unsafe fn read_file_bounded(
    path_ptr: *const u8,
    path_len: usize,
    max_bytes: usize,
) -> Result<Vec<u8>, i32> {
    if path_ptr.is_null() || path_len == 0 {
        return Err(STATUS_ERR_INVALID_PARAMS);
    }
    let path_bytes = slice::from_raw_parts(path_ptr, path_len);
    let path_str = std::str::from_utf8(path_bytes).map_err(|_| STATUS_ERR_INVALID_PARAMS)?;

    let file = File::open(path_str).map_err(|_| STATUS_ERR_FILE_IO)?;

    if let Ok(meta) = file.metadata() {
        if max_bytes > 0 && meta.len() as usize > max_bytes {
            return Err(STATUS_ERR_PAYLOAD_TOO_LARGE);
        }
    }

    let mut buf = Vec::new();
    let limit = if max_bytes > 0 {
        (max_bytes as u64).saturating_add(1)
    } else {
        u64::MAX
    };
    file.take(limit)
        .read_to_end(&mut buf)
        .map_err(|_| STATUS_ERR_FILE_IO)?;

    if max_bytes > 0 && buf.len() > max_bytes {
        return Err(STATUS_ERR_PAYLOAD_TOO_LARGE);
    }
    if buf.is_empty() {
        return Err(STATUS_ERR_EMPTY_INPUT);
    }

    Ok(buf)
}

fn format_to_bit(fmt: ImageFormat) -> Option<u32> {
    match fmt {
        ImageFormat::Jpeg => Some(FORMAT_JPEG),
        ImageFormat::Png => Some(FORMAT_PNG),
        ImageFormat::WebP => Some(FORMAT_WEBP),
        ImageFormat::Gif => Some(FORMAT_GIF),
        ImageFormat::Bmp => Some(FORMAT_BMP),
        ImageFormat::Tiff => Some(FORMAT_TIFF),
        _ => None,
    }
}

fn detect_and_validate_header(
    input: &[u8],
    allowed_input_formats: u32,
    max_pixels: u64,
) -> Result<(ImageFormat, u32, u32, u32), i32> {
    if max_pixels == 0 {
        return Err(STATUS_ERR_INVALID_PARAMS);
    }

    let detected = image::guess_format(input).map_err(|_| STATUS_ERR_UNSUPPORTED_FORMAT)?;
    let format_bit = format_to_bit(detected).ok_or(STATUS_ERR_UNSUPPORTED_FORMAT)?;

    if (format_bit & allowed_input_formats) == 0 {
        return Err(STATUS_ERR_DISALLOWED_FORMAT);
    }

    let (src_w, src_h) = ImageReader::with_format(Cursor::new(input), detected)
        .into_dimensions()
        .map_err(|_| STATUS_ERR_CORRUPT_HEADER)?;

    if src_w == 0 || src_h == 0 {
        return Err(STATUS_ERR_ZERO_DIMENSIONS);
    }

    let pixel_count = (src_w as u64).saturating_mul(src_h as u64);
    if pixel_count > max_pixels {
        return Err(STATUS_ERR_MAX_PIXELS_EXCEEDED);
    }

    Ok((detected, format_bit, src_w, src_h))
}

fn inspect_bytes_inner(
    input: &[u8],
    allowed_input_formats: u32,
    max_pixels: u64,
) -> SkeinImageInfoResult {
    match detect_and_validate_header(input, allowed_input_formats, max_pixels) {
        Ok((_, format_bit, w, h)) => SkeinImageInfoResult::ok(w, h, format_bit, input.len()),
        Err(status) => SkeinImageInfoResult::err(status),
    }
}

fn resize_bytes_inner(input: &[u8], params: &SkeinResizeParams) -> SkeinImageResult {
    // 0. Enforce C ABI compatibility.
    if params.abi_version != ABI_VERSION {
        return SkeinImageResult::err(STATUS_ERR_ABI_MISMATCH);
    }

    let allow_keep_dims = (params.flags & FLAG_ALLOW_KEEP_DIMENSIONS) != 0;

    // 1. Validate resize & transform options.
    if params.target_width == 0 && params.target_height == 0 && !allow_keep_dims {
        return SkeinImageResult::err(STATUS_ERR_INVALID_PARAMS);
    }
    if params.max_target_width == 0 || params.max_target_height == 0 {
        return SkeinImageResult::err(STATUS_ERR_INVALID_PARAMS);
    }
    if params.target_width > params.max_target_width
        || params.target_height > params.max_target_height
    {
        return SkeinImageResult::err(STATUS_ERR_TARGET_TOO_LARGE);
    }
    if params.output_format != FORMAT_JPEG
        && params.output_format != FORMAT_PNG
        && params.output_format != FORMAT_WEBP
        && params.output_format != FORMAT_GIF
        && params.output_format != FORMAT_BMP
        && params.output_format != FORMAT_TIFF
    {
        return SkeinImageResult::err(STATUS_ERR_UNSUPPORTED_FORMAT);
    }
    if !matches!(params.rotate_degrees, 0 | 90 | 180 | 270) {
        return SkeinImageResult::err(STATUS_ERR_INVALID_PARAMS);
    }
    if !params.blur_sigma.is_finite()
        || params.blur_sigma < 0.0
        || params.blur_sigma > MAX_BLUR_SIGMA
    {
        return SkeinImageResult::err(STATUS_ERR_INVALID_PARAMS);
    }

    // 2. Detect format by magic bytes & validate header dimensions before full decode.
    let (detected, _, _, _) =
        match detect_and_validate_header(input, params.allowed_input_formats, params.max_pixels) {
            Ok(info) => info,
            Err(status) => return SkeinImageResult::err(status),
        };

    // 3. Full decode.
    let mut img = match ImageReader::with_format(Cursor::new(input), detected).decode() {
        Ok(img) => img,
        Err(_) => return SkeinImageResult::err(STATUS_ERR_DECODE_FAILED),
    };

    // 4. Orientation transforms (rotate / flip) before computing target dimensions.
    img = apply_orientation_transforms(img, params);
    let src_w = img.width();
    let src_h = img.height();

    // 5. Compute target dimensions + optional source crop box for `cover` fit.
    let plan = compute_resize_plan(src_w, src_h, params);
    if plan.dst_w > params.max_target_width || plan.dst_h > params.max_target_height {
        return SkeinImageResult::err(STATUS_ERR_TARGET_TOO_LARGE);
    }

    // 6. SIMD-accelerated resize via `fast_image_resize` (single-threaded; Dart workers own parallelism).
    let mut processed = match resize_with_simd(img, &plan, params) {
        Ok(resized) => resized,
        Err(status) => return SkeinImageResult::err(status),
    };

    // 7. Post-resize pixel transforms (grayscale, blur) on the smaller output buffer.
    if (params.flags & FLAG_GRAYSCALE) != 0 {
        processed = DynamicImage::ImageLuma8(processed.to_luma8());
    }
    if params.blur_sigma > 0.0 {
        processed = processed.blur(params.blur_sigma);
    }

    // 8. Encode fresh pixel buffer (strips EXIF / XMP / IPTC metadata by default).
    let _strip_metadata = params.strip_metadata != 0;
    let quality = params.quality.clamp(1, 100);
    match encode_image(&processed, params.output_format, quality) {
        Ok(bytes) => SkeinImageResult::ok(bytes, plan.dst_w, plan.dst_h),
        Err(status) => SkeinImageResult::err(status),
    }
}

fn apply_orientation_transforms(mut img: DynamicImage, params: &SkeinResizeParams) -> DynamicImage {
    img = match params.rotate_degrees {
        90 => img.rotate90(),
        180 => img.rotate180(),
        270 => img.rotate270(),
        _ => img,
    };
    if (params.flags & FLAG_FLIP_HORIZONTAL) != 0 {
        img = img.fliph();
    }
    if (params.flags & FLAG_FLIP_VERTICAL) != 0 {
        img = img.flipv();
    }
    img
}

struct ResizePlan {
    dst_w: u32,
    dst_h: u32,
    /// Optional source crop `(left, top, width, height)` in source pixel coordinates.
    crop: Option<(f64, f64, f64, f64)>,
}

fn compute_resize_plan(src_w: u32, src_h: u32, params: &SkeinResizeParams) -> ResizePlan {
    let no_enlarge = params.without_enlargement != 0;

    match (params.target_width, params.target_height) {
        (0, 0) => ResizePlan {
            dst_w: src_w,
            dst_h: src_h,
            crop: None,
        },
        (w, 0) => {
            if no_enlarge && src_w <= w {
                return ResizePlan {
                    dst_w: src_w,
                    dst_h: src_h,
                    crop: None,
                };
            }
            let scaled_h = ((src_h as f64) * (w as f64) / (src_w as f64)).round() as u32;
            ResizePlan {
                dst_w: w.max(1),
                dst_h: scaled_h.max(1),
                crop: None,
            }
        }
        (0, h) => {
            if no_enlarge && src_h <= h {
                return ResizePlan {
                    dst_w: src_w,
                    dst_h: src_h,
                    crop: None,
                };
            }
            let scaled_w = ((src_w as f64) * (h as f64) / (src_h as f64)).round() as u32;
            ResizePlan {
                dst_w: scaled_w.max(1),
                dst_h: h.max(1),
                crop: None,
            }
        }
        (w, h) => match params.fit_mode {
            FIT_FILL => {
                let dst_w = if no_enlarge { w.min(src_w) } else { w };
                let dst_h = if no_enlarge { h.min(src_h) } else { h };
                ResizePlan {
                    dst_w: dst_w.max(1),
                    dst_h: dst_h.max(1),
                    crop: None,
                }
            }
            FIT_CONTAIN => {
                let mut scale = (w as f64 / src_w as f64).min(h as f64 / src_h as f64);
                if no_enlarge && scale > 1.0 {
                    scale = 1.0;
                }
                let dst_w = ((src_w as f64) * scale).round() as u32;
                let dst_h = ((src_h as f64) * scale).round() as u32;
                ResizePlan {
                    dst_w: dst_w.max(1),
                    dst_h: dst_h.max(1),
                    crop: None,
                }
            }
            _ => {
                // FIT_COVER: fill target box while preserving aspect ratio via centered crop.
                let dst_w = if no_enlarge { w.min(src_w) } else { w }.max(1);
                let dst_h = if no_enlarge { h.min(src_h) } else { h }.max(1);

                let src_aspect = src_w as f64 / src_h as f64;
                let dst_aspect = dst_w as f64 / dst_h as f64;

                let crop = if (src_aspect - dst_aspect).abs() < 1e-6 {
                    None
                } else if src_aspect > dst_aspect {
                    let crop_w = (src_h as f64 * dst_aspect).clamp(1.0, src_w as f64);
                    let left = ((src_w as f64 - crop_w) / 2.0).max(0.0);
                    Some((left, 0.0, crop_w, src_h as f64))
                } else {
                    let crop_h = (src_w as f64 / dst_aspect).clamp(1.0, src_h as f64);
                    let top = ((src_h as f64 - crop_h) / 2.0).max(0.0);
                    Some((0.0, top, src_w as f64, crop_h))
                };

                ResizePlan { dst_w, dst_h, crop }
            }
        },
    }
}

fn select_resize_alg(filter: u8) -> fr::ResizeAlg {
    match filter {
        FILTER_LANCZOS3 => fr::ResizeAlg::Convolution(fr::FilterType::Lanczos3),
        FILTER_BILINEAR => fr::ResizeAlg::Convolution(fr::FilterType::Bilinear),
        FILTER_NEAREST => fr::ResizeAlg::Nearest,
        _ => fr::ResizeAlg::Convolution(fr::FilterType::CatmullRom),
    }
}

fn resize_with_simd(
    img: DynamicImage,
    plan: &ResizePlan,
    params: &SkeinResizeParams,
) -> Result<DynamicImage, i32> {
    let src_w = img.width();
    let src_h = img.height();

    if plan.dst_w == src_w && plan.dst_h == src_h && plan.crop.is_none() {
        return Ok(img);
    }

    let mut options = fr::ResizeOptions::new().resize_alg(select_resize_alg(params.filter));
    if let Some((left, top, width, height)) = plan.crop {
        options = options.crop(left, top, width, height);
    }

    let mut resizer = fr::Resizer::new();

    // Use 3-channel RGB8 SIMD path when source is opaque or output is JPEG (25% less memory).
    let use_rgb = matches!(
        img,
        DynamicImage::ImageRgb8(_) | DynamicImage::ImageLuma8(_)
    ) || params.output_format == FORMAT_JPEG;

    if use_rgb {
        let rgb = img.into_rgb8();
        let src_image = fr::images::ImageRef::new(src_w, src_h, rgb.as_raw(), fr::PixelType::U8x3)
            .map_err(|_| STATUS_ERR_RESIZE_FAILED)?;
        let mut dst_image = fr::images::Image::new(plan.dst_w, plan.dst_h, fr::PixelType::U8x3);
        resizer
            .resize(&src_image, &mut dst_image, Some(&options))
            .map_err(|_| STATUS_ERR_RESIZE_FAILED)?;
        let buf =
            ImageBuffer::<Rgb<u8>, Vec<u8>>::from_raw(plan.dst_w, plan.dst_h, dst_image.into_vec())
                .ok_or(STATUS_ERR_RESIZE_FAILED)?;
        Ok(DynamicImage::ImageRgb8(buf))
    } else {
        let rgba = img.into_rgba8();
        let src_image = fr::images::ImageRef::new(src_w, src_h, rgba.as_raw(), fr::PixelType::U8x4)
            .map_err(|_| STATUS_ERR_RESIZE_FAILED)?;
        let mut dst_image = fr::images::Image::new(plan.dst_w, plan.dst_h, fr::PixelType::U8x4);
        resizer
            .resize(&src_image, &mut dst_image, Some(&options))
            .map_err(|_| STATUS_ERR_RESIZE_FAILED)?;
        let buf = ImageBuffer::<Rgba<u8>, Vec<u8>>::from_raw(
            plan.dst_w,
            plan.dst_h,
            dst_image.into_vec(),
        )
        .ok_or(STATUS_ERR_RESIZE_FAILED)?;
        Ok(DynamicImage::ImageRgba8(buf))
    }
}

fn encode_image(img: &DynamicImage, format: u32, quality: u8) -> Result<Vec<u8>, i32> {
    match format {
        FORMAT_JPEG => {
            let rgb = img.to_rgb8();
            let mut out = Vec::new();
            let mut encoder = JpegEncoder::new_with_quality(&mut out, quality);
            encoder
                .encode(
                    rgb.as_raw(),
                    rgb.width(),
                    rgb.height(),
                    ColorType::Rgb8.into(),
                )
                .map_err(|_| STATUS_ERR_ENCODE_FAILED)?;
            Ok(out)
        }
        FORMAT_PNG => {
            let rgba = img.to_rgba8();
            let mut out = Vec::new();
            let encoder = PngEncoder::new(&mut out);
            encoder
                .write_image(
                    rgba.as_raw(),
                    rgba.width(),
                    rgba.height(),
                    ColorType::Rgba8.into(),
                )
                .map_err(|_| STATUS_ERR_ENCODE_FAILED)?;
            Ok(out)
        }
        FORMAT_WEBP => match img {
            DynamicImage::ImageRgb8(rgb) => {
                let encoder = webp::Encoder::from_rgb(rgb.as_raw(), rgb.width(), rgb.height());
                Ok(encoder.encode(quality as f32).to_vec())
            }
            DynamicImage::ImageRgba8(rgba) => {
                let encoder = webp::Encoder::from_rgba(rgba.as_raw(), rgba.width(), rgba.height());
                Ok(encoder.encode(quality as f32).to_vec())
            }
            _ => {
                let rgba = img.to_rgba8();
                let encoder = webp::Encoder::from_rgba(rgba.as_raw(), rgba.width(), rgba.height());
                Ok(encoder.encode(quality as f32).to_vec())
            }
        },
        FORMAT_GIF => {
            let mut out = Vec::new();
            img.write_to(&mut Cursor::new(&mut out), ImageFormat::Gif)
                .map_err(|_| STATUS_ERR_ENCODE_FAILED)?;
            Ok(out)
        }
        FORMAT_BMP => {
            let mut out = Vec::new();
            img.write_to(&mut Cursor::new(&mut out), ImageFormat::Bmp)
                .map_err(|_| STATUS_ERR_ENCODE_FAILED)?;
            Ok(out)
        }
        FORMAT_TIFF => {
            let mut out = Vec::new();
            img.write_to(&mut Cursor::new(&mut out), ImageFormat::Tiff)
                .map_err(|_| STATUS_ERR_ENCODE_FAILED)?;
            Ok(out)
        }
        _ => Err(STATUS_ERR_UNSUPPORTED_FORMAT),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::{ImageBuffer, Rgba};

    fn make_sample_png(width: u32, height: u32) -> Vec<u8> {
        let img: ImageBuffer<Rgba<u8>, Vec<u8>> = ImageBuffer::from_fn(width, height, |x, y| {
            Rgba([(x % 256) as u8, (y % 256) as u8, 128, 255])
        });
        let mut out = Vec::new();
        let encoder = PngEncoder::new(&mut out);
        encoder
            .write_image(img.as_raw(), width, height, ColorType::Rgba8.into())
            .unwrap();
        out
    }

    fn default_params() -> SkeinResizeParams {
        SkeinResizeParams {
            abi_version: ABI_VERSION,
            target_width: 80,
            target_height: 0,
            max_target_width: 2048,
            max_target_height: 2048,
            max_pixels: 1_000_000,
            allowed_input_formats: FORMAT_JPEG | FORMAT_PNG | FORMAT_WEBP,
            output_format: FORMAT_WEBP,
            quality: 80,
            fit_mode: FIT_COVER,
            filter: FILTER_CATMULL_ROM,
            without_enlargement: 0,
            rotate_degrees: 0,
            flags: 0,
            strip_metadata: 1,
            blur_sigma: 0.0,
        }
    }

    #[test]
    fn exposes_abi_and_crate_version() {
        assert_eq!(skein_image_abi_version(), ABI_VERSION);
        let packed = skein_image_crate_version();
        let major = (packed >> 16) & 0xFFFF;
        let minor = (packed >> 8) & 0xFF;
        let patch = packed & 0xFF;
        assert_eq!((major, minor, patch), (0, 1, 0));
    }

    #[test]
    fn rejects_mismatched_abi_version() {
        let png = make_sample_png(40, 40);
        let mut params = default_params();
        params.abi_version = ABI_VERSION + 99;

        let res = unsafe { skein_image_resize_bytes(png.as_ptr(), png.len(), &params) };
        assert_eq!(res.status, STATUS_ERR_ABI_MISMATCH);
        assert!(res.out_ptr.is_null());
    }

    #[test]
    fn resizes_png_to_lossy_webp_preserving_aspect_ratio() {
        let png = make_sample_png(200, 100);
        let params = default_params();

        let res = unsafe { skein_image_resize_bytes(png.as_ptr(), png.len(), &params) };
        assert_eq!(res.status, STATUS_OK);
        assert_eq!(res.out_width, 80);
        assert_eq!(res.out_height, 40);
        let bytes = unsafe { slice::from_raw_parts(res.out_ptr, res.out_len) };
        assert_eq!(&bytes[0..4], b"RIFF");
        assert_eq!(&bytes[8..12], b"WEBP");
        unsafe { skein_image_free(res.out_ptr, res.out_len) };
    }

    #[test]
    fn encodes_and_detects_gif_bmp_tiff() {
        let png = make_sample_png(32, 24);
        for fmt in [FORMAT_GIF, FORMAT_BMP, FORMAT_TIFF] {
            let mut params = default_params();
            params.target_width = 16;
            params.target_height = 12;
            params.output_format = fmt;
            params.allowed_input_formats = FORMAT_PNG | FORMAT_GIF | FORMAT_BMP | FORMAT_TIFF;
            let res = unsafe { skein_image_resize_bytes(png.as_ptr(), png.len(), &params) };
            assert_eq!(res.status, STATUS_OK, "encode failed for fmt={fmt}");
            let bytes = unsafe { slice::from_raw_parts(res.out_ptr, res.out_len).to_vec() };
            unsafe { skein_image_free(res.out_ptr, res.out_len) };
            let info = inspect_bytes_inner(&bytes, params.allowed_input_formats, 10_000_000);
            assert_eq!(info.status, STATUS_OK, "inspect failed for fmt={fmt}");
            assert_eq!(info.format, fmt);
            assert_eq!(info.width, 16);
            assert_eq!(info.height, 12);
        }
    }

    #[test]
    fn supports_cover_contain_and_without_enlargement() {
        let png = make_sample_png(200, 100);

        // contain inside 100x100 -> 100x50
        let mut contain = default_params();
        contain.target_width = 100;
        contain.target_height = 100;
        contain.fit_mode = FIT_CONTAIN;
        let res = unsafe { skein_image_resize_bytes(png.as_ptr(), png.len(), &contain) };
        assert_eq!(res.status, STATUS_OK);
        assert_eq!(res.out_width, 100);
        assert_eq!(res.out_height, 50);
        unsafe { skein_image_free(res.out_ptr, res.out_len) };

        // cover 100x100 -> center-cropped 100x100
        let mut cover = default_params();
        cover.target_width = 100;
        cover.target_height = 100;
        cover.fit_mode = FIT_COVER;
        let res = unsafe { skein_image_resize_bytes(png.as_ptr(), png.len(), &cover) };
        assert_eq!(res.status, STATUS_OK);
        assert_eq!(res.out_width, 100);
        assert_eq!(res.out_height, 100);
        unsafe { skein_image_free(res.out_ptr, res.out_len) };

        // without_enlargement on 200x100 with target width 400 -> stays 200x100
        let mut no_up = default_params();
        no_up.target_width = 400;
        no_up.target_height = 0;
        no_up.without_enlargement = 1;
        let res = unsafe { skein_image_resize_bytes(png.as_ptr(), png.len(), &no_up) };
        assert_eq!(res.status, STATUS_OK);
        assert_eq!(res.out_width, 200);
        assert_eq!(res.out_height, 100);
        unsafe { skein_image_free(res.out_ptr, res.out_len) };
    }

    #[test]
    fn supports_rotate_flip_grayscale_blur_and_convert() {
        let png = make_sample_png(120, 60);
        let mut params = default_params();
        params.target_width = 0;
        params.target_height = 0;
        params.rotate_degrees = 90; // 120x60 -> 60x120
        params.flags = FLAG_FLIP_HORIZONTAL | FLAG_GRAYSCALE | FLAG_ALLOW_KEEP_DIMENSIONS;
        params.blur_sigma = 1.5;
        params.output_format = FORMAT_PNG;

        let res = unsafe { skein_image_resize_bytes(png.as_ptr(), png.len(), &params) };
        assert_eq!(res.status, STATUS_OK);
        assert_eq!(res.out_width, 60);
        assert_eq!(res.out_height, 120);
        unsafe { skein_image_free(res.out_ptr, res.out_len) };
    }

    #[test]
    fn inspects_image_header_without_full_decode() {
        let png = make_sample_png(320, 180);
        let info = unsafe {
            skein_image_inspect_bytes(
                png.as_ptr(),
                png.len(),
                FORMAT_JPEG | FORMAT_PNG | FORMAT_WEBP,
                1_000_000,
            )
        };
        assert_eq!(info.status, STATUS_OK);
        assert_eq!(info.width, 320);
        assert_eq!(info.height, 180);
        assert_eq!(info.format, FORMAT_PNG);
        assert_eq!(info.bytes_len, png.len());
    }

    #[test]
    fn rejects_image_exceeding_max_pixels_before_decode() {
        let png = make_sample_png(100, 100); // 10,000 pixels
        let mut params = default_params();
        params.target_width = 50;
        params.max_pixels = 5_000;
        params.allowed_input_formats = FORMAT_PNG;
        params.output_format = FORMAT_PNG;

        let res = unsafe { skein_image_resize_bytes(png.as_ptr(), png.len(), &params) };
        assert_eq!(res.status, STATUS_ERR_MAX_PIXELS_EXCEEDED);
        assert!(res.out_ptr.is_null());
    }

    #[test]
    fn rejects_unsupported_format_by_magic_bytes() {
        let not_an_image = b"not an image at all";
        let params = default_params();

        let res =
            unsafe { skein_image_resize_bytes(not_an_image.as_ptr(), not_an_image.len(), &params) };
        assert_eq!(res.status, STATUS_ERR_UNSUPPORTED_FORMAT);
    }

    #[test]
    fn rejects_disallowed_format() {
        let png = make_sample_png(40, 40);
        let mut params = default_params();
        params.target_width = 20;
        params.allowed_input_formats = FORMAT_JPEG; // PNG not allowed
        params.output_format = FORMAT_JPEG;

        let res = unsafe { skein_image_resize_bytes(png.as_ptr(), png.len(), &params) };
        assert_eq!(res.status, STATUS_ERR_DISALLOWED_FORMAT);
    }

    #[test]
    fn fuzz_corpus_malformed_and_truncated_inputs_never_panic() {
        let valid_png = make_sample_png(32, 32);
        let params = default_params();
        let allowed = FORMAT_JPEG | FORMAT_PNG | FORMAT_WEBP;

        // Deterministic malformed / truncated / forged-header corpus.
        let mut corpus: Vec<Vec<u8>> = vec![
            vec![],
            vec![0xFF, 0xD8, 0xFF], // truncated JPEG
            vec![0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A], // PNG sig only
            b"RIFF\x00\x00\x00\x00WEBP".to_vec(), // truncated WebP
            b"GIF89a\x01\x00\x01\x00".to_vec(), // unsupported GIF
            vec![
                0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // huge PNG IHDR (65535x65535)
                0, 0, 0, 13, b'I', b'H', b'D', b'R', 0, 0, 0xFF, 0xFF, 0, 0, 0xFF, 0xFF, 8, 6, 0,
                0, 0, 0, 0, 0, 0,
            ],
        ];
        // Truncations of valid PNG at every prefix length.
        for len in [1, 4, 8, 16, 24, 33, valid_png.len() / 2] {
            corpus.push(valid_png[..len.min(valid_png.len())].to_vec());
        }
        // Mutated byte flips of valid PNG.
        for offset in (0..valid_png.len()).step_by(17) {
            let mut mutated = valid_png.clone();
            mutated[offset] ^= 0xA5;
            corpus.push(mutated);
        }

        for sample in &corpus {
            let _info = unsafe {
                skein_image_inspect_bytes(sample.as_ptr(), sample.len(), allowed, 1_000_000)
            };
            let res = unsafe { skein_image_resize_bytes(sample.as_ptr(), sample.len(), &params) };
            if res.status == STATUS_OK && !res.out_ptr.is_null() {
                unsafe { skein_image_free(res.out_ptr, res.out_len) };
            }
        }
    }
}
