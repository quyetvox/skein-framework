/// Pure optional Rust-backed SIMD image processing plugin for Skein
/// (with a pure-Dart fallback backend).
///
/// Offload-ready task entrypoints live in `package:skein_image/tasks.dart`.
library;

export 'src/config.dart';
export 'src/core.dart' show computeInspect, computeResize;
export 'src/errors.dart';
export 'src/ffi_bindings.dart' show NativeImageLibrary, ResizedImageResult;
export 'src/format.dart';
export 'src/local_impl.dart';
export 'src/plugin.dart';
export 'src/processor.dart';
export 'src/pure_dart_backend.dart' show PureDartImageBackend;
export 'src/wire.dart';
