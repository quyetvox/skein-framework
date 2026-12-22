/// Offload-ready SHA-256 and PBKDF2-HMAC-SHA256 hashing plugin for Skein.
///
/// Pure domain plugin (`ADR-014`): zero imports of `dart:isolate` and no
/// direct calls to `Worker.run`. The host project chooses when to offload
/// [sha256DigestTask] and [pbkdf2HashTask] via `app.worker.run(...)` or
/// `req.worker.run(...)`.
library;

export 'src/config.dart';
export 'src/ffi_bindings.dart';
export 'src/plugin.dart';
export 'src/sha256.dart';
export 'src/wire.dart';
export 'tasks.dart';
