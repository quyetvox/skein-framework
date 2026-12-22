#![no_main]

use libfuzzer_sys::fuzz_target;
use skein_image_native::{
    skein_image_free, skein_image_inspect_bytes, skein_image_resize_bytes, SkeinResizeParams,
    ABI_VERSION, FILTER_CATMULL_ROM, FIT_COVER, FORMAT_JPEG, FORMAT_PNG, FORMAT_WEBP, STATUS_OK,
};

fuzz_target!(|data: &[u8]| {
    let allowed = FORMAT_JPEG | FORMAT_PNG | FORMAT_WEBP;

    // 1. Fuzz header inspection.
    let _info = unsafe {
        skein_image_inspect_bytes(data.as_ptr(), data.len(), allowed, 4_000_000)
    };

    // 2. Fuzz full decode + resize + encode path with strict bounds.
    let params = SkeinResizeParams {
        abi_version: ABI_VERSION,
        target_width: 128,
        target_height: 128,
        max_target_width: 512,
        max_target_height: 512,
        max_pixels: 4_000_000,
        allowed_input_formats: allowed,
        output_format: FORMAT_WEBP,
        quality: 75,
        fit_mode: FIT_COVER,
        filter: FILTER_CATMULL_ROM,
        without_enlargement: 0,
        rotate_degrees: 0,
        flags: 0,
        strip_metadata: 1,
        blur_sigma: 0.0,
    };

    let res = unsafe { skein_image_resize_bytes(data.as_ptr(), data.len(), &params) };
    if res.status == STATUS_OK && !res.out_ptr.is_null() {
        unsafe { skein_image_free(res.out_ptr, res.out_len) };
    }
});
