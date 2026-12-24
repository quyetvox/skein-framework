/// CSV, Excel (`.xlsx`/`.xls`/`.ods`), and PDF text extraction plugin for Skein.
///
/// Backed by the Rust `skein_doc` native library running asynchronously on
/// Core's shared `libskein_runtime` thread pool.
library;

export 'src/ffi_bindings.dart';
export 'src/skein_doc_client.dart';
