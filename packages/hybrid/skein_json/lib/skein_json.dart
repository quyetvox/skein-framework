/// Streaming JSON projection and decoding plugin for Skein.
///
/// Reuses Core's shared `libskein_runtime` thread pool via async Dart FFI
/// when available, with a pure-Dart (`dart:convert`) fallback.
library;

export 'src/ffi_bindings.dart';
export 'src/skein_json_client.dart';
