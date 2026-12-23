use std::collections::HashMap;
use std::ffi::c_void;
use std::fmt;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::slice;

use serde::de::{self, DeserializeSeed, IgnoredAny, MapAccess, SeqAccess, Visitor};
use serde::ser::{SerializeMap, SerializeSeq};
use serde::{Deserializer, Serialize, Serializer};
use serde_json::value::RawValue;

pub const ABI_VERSION: u32 = 1;

pub const STATUS_OK: i32 = 0;
pub const STATUS_ERR_INVALID_PARAMS: i32 = 1;
pub const STATUS_ERR_INVALID_JSON: i32 = 2;
pub const STATUS_ERR_INVALID_SELECT: i32 = 3;
pub const STATUS_ERR_PAYLOAD_TOO_LARGE: i32 = 4;
pub const STATUS_ERR_PANIC: i32 = 5;

pub type SkeinJobFn = extern "C" fn(ctx: *mut c_void, status: i32);
pub type SkeinRtSubmitFn = unsafe extern "C" fn(
    job_fn: Option<SkeinJobFn>,
    ctx: *mut c_void,
    deadline_ms: u64,
) -> i32;
pub type SkeinJsonCallbackFn = extern "C" fn(handle: u64, rt_status: i32);

#[repr(C)]
pub struct SkeinJsonResult {
    pub status: i32,
    pub out_ptr: *mut u8,
    pub out_len: usize,
}

impl SkeinJsonResult {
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

/// Recursive field selection tree parsed from a compact JSON spec:
/// - `true` => include entire subtree as raw JSON (zero intermediate DOM)
/// - `{ "key": <SelectNode>, ... }` => include only matching object fields
/// - `[ <SelectNode> ]` => project each element of an array using `<SelectNode>`
enum SelectNode {
    All,
    Object(HashMap<String, SelectNode>),
    Array(Box<SelectNode>),
}

impl SelectNode {
    fn parse(json: &[u8]) -> Result<Self, ()> {
        let value: serde_json::Value = serde_json::from_slice(json).map_err(|_| ())?;
        Self::from_value(value)
    }

    fn from_value(value: serde_json::Value) -> Result<Self, ()> {
        match value {
            serde_json::Value::Bool(true) => Ok(Self::All),
            serde_json::Value::Object(map) => {
                let mut fields = HashMap::with_capacity(map.len());
                for (k, v) in map {
                    if v == serde_json::Value::Bool(false) {
                        continue;
                    }
                    fields.insert(k, Self::from_value(v)?);
                }
                Ok(Self::Object(fields))
            }
            serde_json::Value::Array(arr) if arr.len() == 1 => {
                let item = arr.into_iter().next().unwrap();
                Ok(Self::Array(Box::new(Self::from_value(item)?)))
            }
            _ => Err(()),
        }
    }
}

/// Projected output holding only selected subtrees (`RawValue` slices).
enum Projected<'de> {
    Raw(&'de RawValue),
    Object(Vec<(String, Projected<'de>)>),
    Array(Vec<Projected<'de>>),
    Null,
}

impl<'de> Serialize for Projected<'de> {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        match self {
            Projected::Raw(raw) => raw.serialize(serializer),
            Projected::Object(entries) => {
                let mut map = serializer.serialize_map(Some(entries.len()))?;
                for (k, v) in entries {
                    map.serialize_entry(k, v)?;
                }
                map.end()
            }
            Projected::Array(items) => {
                let mut seq = serializer.serialize_seq(Some(items.len()))?;
                for item in items {
                    seq.serialize_element(item)?;
                }
                seq.end()
            }
            Projected::Null => serializer.serialize_none(),
        }
    }
}

struct ProjectSeed<'a> {
    select: &'a SelectNode,
}

impl<'de, 'a> DeserializeSeed<'de> for ProjectSeed<'a> {
    type Value = Projected<'de>;

    fn deserialize<D: Deserializer<'de>>(self, deserializer: D) -> Result<Self::Value, D::Error> {
        match self.select {
            SelectNode::All => {
                let raw: &'de RawValue = de::Deserialize::deserialize(deserializer)?;
                Ok(Projected::Raw(raw))
            }
            SelectNode::Object(fields) => deserializer.deserialize_any(ObjectProjectVisitor { fields }),
            SelectNode::Array(elem) => deserializer.deserialize_any(ArrayProjectVisitor { elem }),
        }
    }
}

struct ObjectProjectVisitor<'a> {
    fields: &'a HashMap<String, SelectNode>,
}

impl<'de, 'a> Visitor<'de> for ObjectProjectVisitor<'a> {
    type Value = Projected<'de>;

    fn expecting(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("a JSON object or null")
    }

    fn visit_map<A: MapAccess<'de>>(self, mut map: A) -> Result<Self::Value, A::Error> {
        let mut out = Vec::with_capacity(self.fields.len());
        while let Some(key) = map.next_key::<std::borrow::Cow<'de, str>>()? {
            if let Some(child_select) = self.fields.get(key.as_ref()) {
                let value = map.next_value_seed(ProjectSeed { select: child_select })?;
                out.push((key.into_owned(), value));
            } else {
                // Zero-allocation skip for unselected fields!
                let _: IgnoredAny = map.next_value()?;
            }
        }
        Ok(Projected::Object(out))
    }

    fn visit_unit<E: de::Error>(self) -> Result<Self::Value, E> {
        Ok(Projected::Null)
    }

    fn visit_seq<A: SeqAccess<'de>>(self, mut seq: A) -> Result<Self::Value, A::Error> {
        while seq.next_element::<IgnoredAny>()?.is_some() {}
        Ok(Projected::Null)
    }

    fn visit_bool<E: de::Error>(self, _: bool) -> Result<Self::Value, E> {
        Ok(Projected::Null)
    }

    fn visit_i64<E: de::Error>(self, _: i64) -> Result<Self::Value, E> {
        Ok(Projected::Null)
    }

    fn visit_u64<E: de::Error>(self, _: u64) -> Result<Self::Value, E> {
        Ok(Projected::Null)
    }

    fn visit_f64<E: de::Error>(self, _: f64) -> Result<Self::Value, E> {
        Ok(Projected::Null)
    }

    fn visit_str<E: de::Error>(self, _: &str) -> Result<Self::Value, E> {
        Ok(Projected::Null)
    }
}

struct ArrayProjectVisitor<'a> {
    elem: &'a SelectNode,
}

impl<'de, 'a> Visitor<'de> for ArrayProjectVisitor<'a> {
    type Value = Projected<'de>;

    fn expecting(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("a JSON array or null")
    }

    fn visit_seq<A: SeqAccess<'de>>(self, mut seq: A) -> Result<Self::Value, A::Error> {
        let mut items = Vec::new();
        while let Some(item) = seq.next_element_seed(ProjectSeed { select: self.elem })? {
            items.push(item);
        }
        Ok(Projected::Array(items))
    }

    fn visit_unit<E: de::Error>(self) -> Result<Self::Value, E> {
        Ok(Projected::Null)
    }

    fn visit_map<A: MapAccess<'de>>(self, mut map: A) -> Result<Self::Value, A::Error> {
        while map.next_entry::<IgnoredAny, IgnoredAny>()?.is_some() {}
        Ok(Projected::Null)
    }

    fn visit_bool<E: de::Error>(self, _: bool) -> Result<Self::Value, E> {
        Ok(Projected::Null)
    }

    fn visit_i64<E: de::Error>(self, _: i64) -> Result<Self::Value, E> {
        Ok(Projected::Null)
    }

    fn visit_u64<E: de::Error>(self, _: u64) -> Result<Self::Value, E> {
        Ok(Projected::Null)
    }

    fn visit_f64<E: de::Error>(self, _: f64) -> Result<Self::Value, E> {
        Ok(Projected::Null)
    }

    fn visit_str<E: de::Error>(self, _: &str) -> Result<Self::Value, E> {
        Ok(Projected::Null)
    }
}

fn pick_inner(input: &[u8], select_json: &[u8], max_bytes: usize) -> SkeinJsonResult {
    if max_bytes > 0 && input.len() > max_bytes {
        return SkeinJsonResult::err(STATUS_ERR_PAYLOAD_TOO_LARGE);
    }
    let select = match SelectNode::parse(select_json) {
        Ok(s) => s,
        Err(_) => return SkeinJsonResult::err(STATUS_ERR_INVALID_SELECT),
    };
    let mut de = serde_json::Deserializer::from_slice(input);
    let projected = match (ProjectSeed { select: &select }).deserialize(&mut de) {
        Ok(p) => p,
        Err(_) => return SkeinJsonResult::err(STATUS_ERR_INVALID_JSON),
    };
    if de.end().is_err() {
        return SkeinJsonResult::err(STATUS_ERR_INVALID_JSON);
    }
    match serde_json::to_vec(&projected) {
        Ok(bytes) => SkeinJsonResult::ok(bytes),
        Err(_) => SkeinJsonResult::err(STATUS_ERR_INVALID_JSON),
    }
}

#[no_mangle]
pub extern "C" fn skein_json_abi_version() -> u32 {
    ABI_VERSION
}

/// Synchronously projects JSON bytes using a JSON selection tree.
///
/// # Safety
/// - `input_ptr` must be valid for reads of `input_len` bytes.
/// - `select_ptr` must be valid for reads of `select_len` bytes.
/// - When `status == STATUS_OK`, caller must free `out_ptr` via `skein_json_free`.
#[no_mangle]
pub unsafe extern "C" fn skein_json_pick(
    input_ptr: *const u8,
    input_len: usize,
    select_ptr: *const u8,
    select_len: usize,
    max_bytes: usize,
) -> SkeinJsonResult {
    if input_ptr.is_null() || input_len == 0 || select_ptr.is_null() || select_len == 0 {
        return SkeinJsonResult::err(STATUS_ERR_INVALID_PARAMS);
    }
    let result = catch_unwind(AssertUnwindSafe(|| {
        let input = slice::from_raw_parts(input_ptr, input_len);
        let select = slice::from_raw_parts(select_ptr, select_len);
        pick_inner(input, select, max_bytes)
    }));
    result.unwrap_or_else(|_| SkeinJsonResult::err(STATUS_ERR_PANIC))
}

struct PickJobCtx {
    input: Vec<u8>,
    select: Vec<u8>,
    max_bytes: usize,
    out_result_ptr: *mut SkeinJsonResult,
    handle: u64,
    callback: SkeinJsonCallbackFn,
}

// SAFETY: `out_result_ptr` is owned by the Dart caller and guaranteed alive
// until `callback(handle, rt_status)` completes on the Dart isolate.
unsafe impl Send for PickJobCtx {}

extern "C" fn pick_job_entry(ctx: *mut c_void, rt_status: i32) {
    if ctx.is_null() {
        return;
    }
    let job = unsafe { Box::from_raw(ctx as *mut PickJobCtx) };
    let final_rt_status = if rt_status != STATUS_OK {
        rt_status
    } else {
        let res = catch_unwind(AssertUnwindSafe(|| {
            pick_inner(&job.input, &job.select, job.max_bytes)
        }))
        .unwrap_or_else(|_| SkeinJsonResult::err(STATUS_ERR_PANIC));
        unsafe {
            *job.out_result_ptr = res;
        }
        STATUS_OK
    };
    (job.callback)(job.handle, final_rt_status);
}

/// Submits streaming JSON projection to Core's shared `libskein_runtime` thread pool.
///
/// Copies `input_ptr` and `select_ptr` synchronously before returning so the
/// caller may free them immediately. `out_result_ptr` must remain valid until
/// `callback(handle, rt_status)` runs.
#[no_mangle]
pub unsafe extern "C" fn skein_json_pick_async(
    submit_fn: Option<SkeinRtSubmitFn>,
    input_ptr: *const u8,
    input_len: usize,
    select_ptr: *const u8,
    select_len: usize,
    max_bytes: usize,
    out_result_ptr: *mut SkeinJsonResult,
    deadline_ms: u64,
    handle: u64,
    callback: Option<SkeinJsonCallbackFn>,
) -> i32 {
    let (Some(submit), Some(cb)) = (submit_fn, callback) else {
        return STATUS_ERR_INVALID_PARAMS;
    };
    if input_ptr.is_null()
        || input_len == 0
        || select_ptr.is_null()
        || select_len == 0
        || out_result_ptr.is_null()
    {
        return STATUS_ERR_INVALID_PARAMS;
    }

    let result = catch_unwind(AssertUnwindSafe(|| {
        let input = slice::from_raw_parts(input_ptr, input_len).to_vec();
        let select = slice::from_raw_parts(select_ptr, select_len).to_vec();
        let ctx = Box::new(PickJobCtx {
            input,
            select,
            max_bytes,
            out_result_ptr,
            handle,
            callback: cb,
        });
        let raw_ctx = Box::into_raw(ctx);
        let status = submit(Some(pick_job_entry), raw_ctx as *mut c_void, deadline_ms);
        if status != STATUS_OK {
            drop(Box::from_raw(raw_ctx));
        }
        status
    }));

    result.unwrap_or(STATUS_ERR_PANIC)
}

/// Frees an output buffer allocated by `skein_json_pick` / `skein_json_pick_async`.
///
/// # Safety
/// Must be called at most once for a `(data, len)` returned by this library.
#[no_mangle]
pub unsafe extern "C" fn skein_json_free(data: *mut u8, len: usize) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if !data.is_null() && len > 0 {
            let slice_ptr = std::ptr::slice_from_raw_parts_mut(data, len);
            drop(Box::from_raw(slice_ptr));
        }
    }));
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn picks_nested_fields_and_skips_unselected_subtrees() {
        let input = br#"{
            "event": "order.paid",
            "data": {
                "order": { "id": "ORD-999", "total": 500000, "extra": "ignored" },
                "huge_logs": [1, 2, 3, {"nested": [true, null, "skip"]}]
            },
            "unused": "nope"
        }"#;
        let select = br#"{"event":true,"data":{"order":{"id":true,"total":true}}}"#;

        let res = pick_inner(input, select, 0);
        assert_eq!(res.status, STATUS_OK);
        let out = unsafe { slice::from_raw_parts(res.out_ptr, res.out_len) };
        let parsed: serde_json::Value = serde_json::from_slice(out).unwrap();
        assert_eq!(
            parsed,
            serde_json::json!({
                "event": "order.paid",
                "data": {
                    "order": { "id": "ORD-999", "total": 500000 }
                }
            })
        );
        unsafe { skein_json_free(res.out_ptr, res.out_len) };
    }

    #[test]
    fn picks_array_element_projection() {
        let input = br#"{"items":[{"id":1,"name":"a","blob":"xxx"},{"id":2,"name":"b","blob":"yyy"}]}"#;
        let select = br#"{"items":[{"id":true,"name":true}]}"#;
        let res = pick_inner(input, select, 0);
        assert_eq!(res.status, STATUS_OK);
        let out = unsafe { slice::from_raw_parts(res.out_ptr, res.out_len) };
        let parsed: serde_json::Value = serde_json::from_slice(out).unwrap();
        assert_eq!(
            parsed,
            serde_json::json!({
                "items": [
                    {"id": 1, "name": "a"},
                    {"id": 2, "name": "b"}
                ]
            })
        );
        unsafe { skein_json_free(res.out_ptr, res.out_len) };
    }

    #[test]
    fn rejects_invalid_json_and_payload_limit() {
        let res = pick_inner(b"{bad", br#"{"a":true}"#, 0);
        assert_eq!(res.status, STATUS_ERR_INVALID_JSON);

        let res2 = pick_inner(br#"{"a":1}"#, br#"{"a":true}"#, 3);
        assert_eq!(res2.status, STATUS_ERR_PAYLOAD_TOO_LARGE);
    }

    #[test]
    fn rejects_trailing_garbage() {
        let res = pick_inner(br#"{"a":1} garbage"#, br#"{"a":true}"#, 0);
        assert_eq!(res.status, STATUS_ERR_INVALID_JSON);
    }
}
