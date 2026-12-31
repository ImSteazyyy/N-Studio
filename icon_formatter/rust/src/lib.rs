pub mod api;
mod frb_generated;

#[unsafe(no_mangle)]
pub extern "C" fn nstudio_set_light_tuning(strength_bps: u32, contact_shadow: u8) {
    let _ = std::panic::catch_unwind(|| {
        icon_core::ratio_lock::set_light_tuning(
            strength_bps as f32 / 100.0,
            contact_shadow != 0,
        );
    });
}

/// Runs a parallel Rayon WYSIWYG counterpart batch from a UTF-8 JSON buffer.
/// Allocates and returns a heap UTF-8 buffer via `out_ptr` / `out_len` that
/// Dart frees with `nstudio_free_rust_buf`.
/// Returns `0` on success, `-1` on null pointers, `-2` on invalid UTF-8, and
/// `-3` if a Rust panic is caught before crossing the C ABI boundary.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nstudio_counterpart_batch_json(
    req_ptr: *const u8,
    req_len: usize,
    out_ptr: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    if req_ptr.is_null() || out_ptr.is_null() || out_len.is_null() {
        return -1;
    }
    let req_slice = unsafe { std::slice::from_raw_parts(req_ptr, req_len) };
    let Ok(req_str) = std::str::from_utf8(req_slice) else {
        return -2;
    };
    let Ok(resp_json) = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        icon_core::counterpart::process_batch_json(req_str)
    })) else {
        unsafe {
            *out_ptr = std::ptr::null_mut();
            *out_len = 0;
        }
        return -3;
    };
    let mut boxed = resp_json.into_bytes().into_boxed_slice();
    let len = boxed.len();
    let ptr = boxed.as_mut_ptr();
    std::mem::forget(boxed);
    unsafe {
        *out_ptr = ptr;
        *out_len = len;
    }
    0
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nstudio_free_rust_buf(ptr: *mut u8, len: usize) {
    if !ptr.is_null() && len > 0 {
        unsafe {
            let slice_ptr = std::ptr::slice_from_raw_parts_mut(ptr, len);
            drop(Box::from_raw(slice_ptr));
        }
    }
}

#[cfg(test)]
mod ffi_contract_tests {
    use super::*;

    #[test]
    fn counterpart_batch_rejects_null_pointers() {
        let mut out_ptr: *mut u8 = std::ptr::null_mut();
        let mut out_len: usize = 0;
        let rc = unsafe {
            nstudio_counterpart_batch_json(std::ptr::null(), 0, &mut out_ptr, &mut out_len)
        };
        assert_eq!(rc, -1);
    }

    #[test]
    fn counterpart_batch_rejects_invalid_utf8() {
        let bad = [0xffu8, 0xfeu8];
        let mut out_ptr: *mut u8 = std::ptr::null_mut();
        let mut out_len: usize = 0;
        let rc = unsafe {
            nstudio_counterpart_batch_json(bad.as_ptr(), bad.len(), &mut out_ptr, &mut out_len)
        };
        assert_eq!(rc, -2);
    }

    #[test]
    fn counterpart_batch_handles_empty_json_and_free() {
        let req = b"{}";
        let mut out_ptr: *mut u8 = std::ptr::null_mut();
        let mut out_len: usize = 0;
        let rc = unsafe {
            nstudio_counterpart_batch_json(req.as_ptr(), req.len(), &mut out_ptr, &mut out_len)
        };
        assert_eq!(rc, 0);
        assert!(!out_ptr.is_null());
        assert!(out_len > 0);
        unsafe {
            nstudio_free_rust_buf(out_ptr, out_len);
            nstudio_free_rust_buf(std::ptr::null_mut(), 0);
        }
    }

    #[test]
    fn set_light_tuning_clamps_without_panic() {
        nstudio_set_light_tuning(100, 1);
        nstudio_set_light_tuning(0, 0);
    }
}
