use std::ffi::c_void;
use std::io::Cursor;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::slice;

use calamine::{open_workbook_auto_from_rs, Data, Reader};
use serde_json::{Map, Value};

pub const ABI_VERSION: u32 = 1;

pub const STATUS_OK: i32 = 0;
pub const STATUS_ERR_INVALID_PARAMS: i32 = 1;
pub const STATUS_ERR_PARSE_FAILED: i32 = 2;
pub const STATUS_ERR_PAYLOAD_TOO_LARGE: i32 = 3;
pub const STATUS_ERR_SHEET_NOT_FOUND: i32 = 4;
pub const STATUS_ERR_PANIC: i32 = 5;

pub const KIND_CSV: u32 = 1;
pub const KIND_EXCEL: u32 = 2;
pub const KIND_PDF: u32 = 3;

pub type SkeinJobFn = extern "C" fn(ctx: *mut c_void, status: i32);
pub type SkeinRtSubmitFn =
    unsafe extern "C" fn(job_fn: Option<SkeinJobFn>, ctx: *mut c_void, deadline_ms: u64) -> i32;
pub type SkeinDocCallbackFn = extern "C" fn(handle: u64, rt_status: i32);

#[repr(C)]
pub struct SkeinDocResult {
    pub status: i32,
    pub out_ptr: *mut u8,
    pub out_len: usize,
}

impl SkeinDocResult {
    fn ok(bytes: Vec<u8>) -> Self {
        let boxed: Box<[u8]> = bytes.into_boxed_slice();
        let out_len = boxed.len();
        let out_ptr = Box::into_raw(boxed) as *mut u8;
        Self {
            status: STATUS_OK,
            out_ptr,
            out_len,
        }
    }

    const fn err(status: i32) -> Self {
        Self {
            status,
            out_ptr: std::ptr::null_mut(),
            out_len: 0,
        }
    }
}

fn check_size(len: usize, max_bytes: usize) -> Result<(), i32> {
    if max_bytes > 0 && len > max_bytes {
        return Err(STATUS_ERR_PAYLOAD_TOO_LARGE);
    }
    Ok(())
}

fn parse_csv_inner(input: &[u8], delimiter: u8, has_header: bool) -> Result<Vec<u8>, i32> {
    let mut rdr = csv::ReaderBuilder::new()
        .delimiter(if delimiter == 0 { b',' } else { delimiter })
        .has_headers(has_header)
        .flexible(true)
        .from_reader(Cursor::new(input));

    if has_header {
        let headers: Vec<String> = rdr
            .headers()
            .map_err(|_| STATUS_ERR_PARSE_FAILED)?
            .iter()
            .map(|h| h.to_string())
            .collect();
        let mut rows = Vec::new();
        for record in rdr.records() {
            let rec = record.map_err(|_| STATUS_ERR_PARSE_FAILED)?;
            let mut obj = Map::with_capacity(headers.len());
            for (i, key) in headers.iter().enumerate() {
                let val = rec.get(i).unwrap_or("");
                obj.insert(key.clone(), Value::String(val.to_string()));
            }
            rows.push(Value::Object(obj));
        }
        serde_json::to_vec(&Value::Array(rows)).map_err(|_| STATUS_ERR_PARSE_FAILED)
    } else {
        let mut rows = Vec::new();
        for record in rdr.records() {
            let rec = record.map_err(|_| STATUS_ERR_PARSE_FAILED)?;
            let cols: Vec<Value> = rec.iter().map(|v| Value::String(v.to_string())).collect();
            rows.push(Value::Array(cols));
        }
        serde_json::to_vec(&Value::Array(rows)).map_err(|_| STATUS_ERR_PARSE_FAILED)
    }
}

fn cell_to_json(cell: &Data) -> Value {
    match cell {
        Data::Int(v) => Value::from(*v),
        Data::Float(v) => serde_json::Number::from_f64(*v)
            .map(Value::Number)
            .unwrap_or(Value::Null),
        Data::String(s) => Value::String(s.clone()),
        Data::Bool(b) => Value::Bool(*b),
        Data::DateTime(dt) => Value::from(dt.as_f64()),
        Data::DateTimeIso(s) | Data::DurationIso(s) => Value::String(s.clone()),
        Data::Error(_) | Data::Empty => Value::Null,
    }
}

fn parse_excel_inner(input: &[u8], sheet_index: usize) -> Result<Vec<u8>, i32> {
    let mut workbook =
        open_workbook_auto_from_rs(Cursor::new(input)).map_err(|_| STATUS_ERR_PARSE_FAILED)?;
    let sheet_names = workbook.sheet_names().to_vec();
    let sheet_name = sheet_names
        .get(sheet_index)
        .ok_or(STATUS_ERR_SHEET_NOT_FOUND)?;
    let range = workbook
        .worksheet_range(sheet_name)
        .map_err(|_| STATUS_ERR_PARSE_FAILED)?;

    let mut rows = Vec::with_capacity(range.height());
    for row in range.rows() {
        let cols: Vec<Value> = row.iter().map(cell_to_json).collect();
        rows.push(Value::Array(cols));
    }

    let mut out = Map::new();
    out.insert("sheet".to_string(), Value::String(sheet_name.clone()));
    out.insert(
        "sheets".to_string(),
        Value::Array(sheet_names.into_iter().map(Value::String).collect()),
    );
    out.insert("rows".to_string(), Value::Array(rows));
    serde_json::to_vec(&Value::Object(out)).map_err(|_| STATUS_ERR_PARSE_FAILED)
}

fn parse_pdf_inner(input: &[u8]) -> Result<Vec<u8>, i32> {
    let text = pdf_extract::extract_text_from_mem(input).map_err(|_| STATUS_ERR_PARSE_FAILED)?;
    Ok(text.into_bytes())
}

fn parse_dispatch(
    kind: u32,
    input: &[u8],
    arg1: u32,
    arg2: u32,
    max_bytes: usize,
) -> SkeinDocResult {
    if let Err(status) = check_size(input.len(), max_bytes) {
        return SkeinDocResult::err(status);
    }
    let res = match kind {
        KIND_CSV => parse_csv_inner(input, arg1 as u8, arg2 != 0),
        KIND_EXCEL => parse_excel_inner(input, arg1 as usize),
        KIND_PDF => parse_pdf_inner(input),
        _ => return SkeinDocResult::err(STATUS_ERR_INVALID_PARAMS),
    };
    match res {
        Ok(bytes) => SkeinDocResult::ok(bytes),
        Err(status) => SkeinDocResult::err(status),
    }
}

#[no_mangle]
pub extern "C" fn skein_doc_abi_version() -> u32 {
    ABI_VERSION
}

#[no_mangle]
pub unsafe extern "C" fn skein_doc_csv_to_json(
    input_ptr: *const u8,
    input_len: usize,
    delimiter: u8,
    has_header: u8,
    max_bytes: usize,
) -> SkeinDocResult {
    if input_ptr.is_null() && input_len > 0 {
        return SkeinDocResult::err(STATUS_ERR_INVALID_PARAMS);
    }
    catch_unwind(AssertUnwindSafe(|| {
        let input = if input_len == 0 {
            &[]
        } else {
            slice::from_raw_parts(input_ptr, input_len)
        };
        parse_dispatch(
            KIND_CSV,
            input,
            delimiter as u32,
            has_header as u32,
            max_bytes,
        )
    }))
    .unwrap_or_else(|_| SkeinDocResult::err(STATUS_ERR_PANIC))
}

#[no_mangle]
pub unsafe extern "C" fn skein_doc_excel_to_json(
    input_ptr: *const u8,
    input_len: usize,
    sheet_index: u32,
    max_bytes: usize,
) -> SkeinDocResult {
    if input_ptr.is_null() || input_len == 0 {
        return SkeinDocResult::err(STATUS_ERR_INVALID_PARAMS);
    }
    catch_unwind(AssertUnwindSafe(|| {
        let input = slice::from_raw_parts(input_ptr, input_len);
        parse_dispatch(KIND_EXCEL, input, sheet_index, 0, max_bytes)
    }))
    .unwrap_or_else(|_| SkeinDocResult::err(STATUS_ERR_PANIC))
}

#[no_mangle]
pub unsafe extern "C" fn skein_doc_pdf_to_text(
    input_ptr: *const u8,
    input_len: usize,
    max_bytes: usize,
) -> SkeinDocResult {
    if input_ptr.is_null() || input_len == 0 {
        return SkeinDocResult::err(STATUS_ERR_INVALID_PARAMS);
    }
    catch_unwind(AssertUnwindSafe(|| {
        let input = slice::from_raw_parts(input_ptr, input_len);
        parse_dispatch(KIND_PDF, input, 0, 0, max_bytes)
    }))
    .unwrap_or_else(|_| SkeinDocResult::err(STATUS_ERR_PANIC))
}

struct AsyncDocJob {
    kind: u32,
    input: Vec<u8>,
    arg1: u32,
    arg2: u32,
    max_bytes: usize,
    out_result_ptr: *mut SkeinDocResult,
    handle: u64,
    callback: SkeinDocCallbackFn,
}

extern "C" fn run_async_doc_job(ctx: *mut c_void, rt_status: i32) {
    if ctx.is_null() {
        return;
    }
    let job = unsafe { Box::from_raw(ctx as *mut AsyncDocJob) };
    if rt_status != STATUS_OK {
        (job.callback)(job.handle, rt_status);
        return;
    }
    let result = catch_unwind(AssertUnwindSafe(|| {
        parse_dispatch(job.kind, &job.input, job.arg1, job.arg2, job.max_bytes)
    }))
    .unwrap_or_else(|_| SkeinDocResult::err(STATUS_ERR_PANIC));
    unsafe {
        if !job.out_result_ptr.is_null() {
            std::ptr::write(job.out_result_ptr, result);
        }
    }
    (job.callback)(job.handle, STATUS_OK);
}

#[no_mangle]
pub unsafe extern "C" fn skein_doc_parse_async(
    submit_fn: Option<SkeinRtSubmitFn>,
    kind: u32,
    input_ptr: *const u8,
    input_len: usize,
    arg1: u32,
    arg2: u32,
    max_bytes: usize,
    out_result_ptr: *mut SkeinDocResult,
    deadline_ms: u64,
    handle: u64,
    callback: Option<SkeinDocCallbackFn>,
) -> i32 {
    let (Some(submit), Some(cb)) = (submit_fn, callback) else {
        return STATUS_ERR_INVALID_PARAMS;
    };
    if out_result_ptr.is_null() || (input_ptr.is_null() && input_len > 0) {
        return STATUS_ERR_INVALID_PARAMS;
    }
    let input = if input_len == 0 {
        Vec::new()
    } else {
        slice::from_raw_parts(input_ptr, input_len).to_vec()
    };
    let job = Box::new(AsyncDocJob {
        kind,
        input,
        arg1,
        arg2,
        max_bytes,
        out_result_ptr,
        handle,
        callback: cb,
    });
    let ctx = Box::into_raw(job) as *mut c_void;
    let status = submit(Some(run_async_doc_job), ctx, deadline_ms);
    if status != STATUS_OK {
        drop(Box::from_raw(ctx as *mut AsyncDocJob));
    }
    status
}

#[no_mangle]
pub unsafe extern "C" fn skein_doc_free(ptr: *mut u8, len: usize) {
    if ptr.is_null() || len == 0 {
        return;
    }
    let slice_ptr = std::ptr::slice_from_raw_parts_mut(ptr, len);
    drop(Box::from_raw(slice_ptr));
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_csv_with_header() {
        let data = b"name,age\nAlice,30\nBob,25\n";
        let out = parse_csv_inner(data, b',', true).unwrap();
        let parsed: Value = serde_json::from_slice(&out).unwrap();
        assert_eq!(parsed.as_array().unwrap().len(), 2);
        assert_eq!(parsed[0]["name"], "Alice");
        assert_eq!(parsed[1]["age"], "25");
    }

    #[test]
    fn parses_csv_without_header_and_custom_delimiter() {
        let data = b"a;b;c\n1;2;3\n";
        let out = parse_csv_inner(data, b';', false).unwrap();
        let parsed: Value = serde_json::from_slice(&out).unwrap();
        assert_eq!(parsed[0][1], "b");
        assert_eq!(parsed[1][2], "3");
    }

    #[test]
    fn enforces_max_bytes() {
        assert_eq!(check_size(100, 50), Err(STATUS_ERR_PAYLOAD_TOO_LARGE));
        assert_eq!(check_size(50, 50), Ok(()));
    }

    #[test]
    fn invalid_excel_returns_parse_error() {
        assert_eq!(
            parse_excel_inner(b"not an excel file", 0),
            Err(STATUS_ERR_PARSE_FAILED)
        );
    }

    #[test]
    fn invalid_pdf_returns_parse_error() {
        assert_eq!(
            parse_pdf_inner(b"not a pdf file"),
            Err(STATUS_ERR_PARSE_FAILED)
        );
    }
}
