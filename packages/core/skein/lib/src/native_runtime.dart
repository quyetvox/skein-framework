import 'dart:ffi' as ffi;

import 'native_lib.dart';

/// Expected C ABI version for `libskein_runtime`.
const int skeinRuntimeAbiVersion = 1;

/// C ABI status codes returned by `libskein_runtime` and async native plugins.
final class SkeinRuntimeStatus {
  const SkeinRuntimeStatus._();

  /// Operation succeeded.
  static const int ok = 0;

  /// Invalid pointers, lengths, or parameters were passed across FFI.
  static const int errInvalidParams = 1;

  /// The bounded runtime queue is full.
  static const int errOverloaded = 2;

  /// The task deadline expired before a worker thread picked it up.
  static const int errTimeout = 3;

  /// The native runtime is stopped or shutting down.
  static const int errShutdown = 4;

  /// An unexpected panic was caught at the FFI boundary.
  static const int errPanic = 5;
}

/// Native callback executed on a `libskein_runtime` worker thread.
typedef SkeinJobFnNative = ffi.Void Function(
  ffi.Pointer<ffi.Void> ctx,
  ffi.Int32 status,
);

/// C ABI signature for `skein_rt_submit`.
typedef SkeinRtSubmitNative = ffi.Int32 Function(
  ffi.Pointer<ffi.NativeFunction<SkeinJobFnNative>> jobFn,
  ffi.Pointer<ffi.Void> ctx,
  ffi.Uint64 deadlineMs,
);

typedef _AbiVersionNative = ffi.Uint32 Function();
typedef _AbiVersionDart = int Function();

typedef _InitNative = ffi.Int32 Function(
  ffi.Size maxQueue,
  ffi.Uint32 threadsOverride,
);
typedef _InitDart = int Function(int maxQueue, int threadsOverride);

typedef _ThreadCountNative = ffi.Uint32 Function();
typedef _ThreadCountDart = int Function();

typedef _QueueDepthNative = ffi.Size Function();
typedef _QueueDepthDart = int Function();

typedef _ShutdownNative = ffi.Int32 Function(ffi.Uint8 drain);
typedef _ShutdownDart = int Function(int drain);

/// Thrown when the shared native runtime bounded queue is full (HTTP 503).
class NativeRuntimeOverloaded implements Exception {
  /// Creates a [NativeRuntimeOverloaded] exception.
  const NativeRuntimeOverloaded([
    this.message = 'Native runtime queue is full.',
  ]);

  /// Human-readable error message.
  final String message;

  @override
  String toString() => 'NativeRuntimeOverloaded: $message';
}

/// Thrown when a native runtime job exceeds its deadline before starting (HTTP 504).
class NativeRuntimeTimeout implements Exception {
  /// Creates a [NativeRuntimeTimeout] exception.
  const NativeRuntimeTimeout([
    this.message = 'Native runtime task exceeded its deadline.',
  ]);

  /// Human-readable error message.
  final String message;

  @override
  String toString() => 'NativeRuntimeTimeout: $message';
}

/// Thrown when submitting to a stopped or shutting-down native runtime (HTTP 503).
class NativeRuntimeShutdown implements Exception {
  /// Creates a [NativeRuntimeShutdown] exception.
  const NativeRuntimeShutdown([
    this.message = 'Native runtime is not running.',
  ]);

  /// Human-readable error message.
  final String message;

  @override
  String toString() => 'NativeRuntimeShutdown: $message';
}

/// Converts a non-zero [SkeinRuntimeStatus] code into a typed exception/error.
Object nativeRuntimeStatusToException(int status, {String? operation}) {
  final prefix = operation != null ? '$operation: ' : '';
  return switch (status) {
    SkeinRuntimeStatus.errOverloaded =>
      NativeRuntimeOverloaded('${prefix}queue is full.'),
    SkeinRuntimeStatus.errTimeout =>
      NativeRuntimeTimeout('${prefix}deadline expired.'),
    SkeinRuntimeStatus.errShutdown =>
      NativeRuntimeShutdown('${prefix}runtime is shut down.'),
    _ => StateError('${prefix}failed with native runtime status $status.'),
  };
}

/// Handle to Core's shared CPU/cgroup-aware native thread pool (`libskein_runtime`).
///
/// Plugins receive [submitPointer] directly via C ABI so they can enqueue
/// heavy CPU work onto the single bounded pool without spawning per-plugin
/// thread pools or Dart worker isolates.
class NativeRuntime {
  NativeRuntime._(
    this._initFn,
    this._threadCountFn,
    this._queueDepthFn,
    this._shutdownFn,
    this.submitPointer,
  );

  final _InitDart _initFn;
  final _ThreadCountDart _threadCountFn;
  final _QueueDepthDart _queueDepthFn;
  final _ShutdownDart _shutdownFn;

  /// Raw C function pointer to `skein_rt_submit` for direct plugin calls.
  final ffi.Pointer<ffi.NativeFunction<SkeinRtSubmitNative>> submitPointer;

  bool _initialized = false;

  static final Map<String, NativeRuntime> _cache = {};

  /// Whether this handle has called [init] and not yet called [shutdown].
  bool get isInitialized => _initialized;

  /// Active worker thread count in the native pool (`0` when stopped).
  int get threadCount => _threadCountFn();

  /// Current number of queued native jobs waiting to start.
  int get queueDepth => _queueDepthFn();

  /// Attempts to locate and load `libskein_runtime`, returning `null` if not
  /// present or ABI-incompatible (pure-Dart apps continue unaffected).
  static NativeRuntime? tryLoad({
    String? libraryPath,
    String? nativeDir,
  }) {
    final fileName = NativeLibraryResolver.fileNameFor('skein_runtime');
    final resolved = NativeLibraryResolver.tryResolve(
      'skein_runtime',
      explicitPath: libraryPath,
      nativeDir: nativeDir,
      envOverrideKey: 'SKEIN_RUNTIME_NATIVE_LIB',
      packageName: 'skein',
      devFallbacks: <String>[
        'native/target/release/$fileName',
        'packages/core/skein/native/target/release/$fileName',
        '../../core/skein/native/target/release/$fileName',
        '../../../packages/core/skein/native/target/release/$fileName',
      ],
    );
    if (resolved == null) return null;

    final cached = _cache[resolved];
    if (cached != null) return cached;

    try {
      final lib = ffi.DynamicLibrary.open(resolved);
      final abiFn = lib
          .lookup<ffi.NativeFunction<_AbiVersionNative>>('skein_rt_abi_version')
          .asFunction<_AbiVersionDart>();
      if (abiFn() != skeinRuntimeAbiVersion) {
        return null;
      }

      final initFn = lib
          .lookup<ffi.NativeFunction<_InitNative>>('skein_rt_init')
          .asFunction<_InitDart>();
      final threadCountFn = lib
          .lookup<ffi.NativeFunction<_ThreadCountNative>>(
              'skein_rt_thread_count')
          .asFunction<_ThreadCountDart>();
      final queueDepthFn = lib
          .lookup<ffi.NativeFunction<_QueueDepthNative>>('skein_rt_queue_depth')
          .asFunction<_QueueDepthDart>();
      final shutdownFn = lib
          .lookup<ffi.NativeFunction<_ShutdownNative>>('skein_rt_shutdown')
          .asFunction<_ShutdownDart>();
      final submitPtr = lib
          .lookup<ffi.NativeFunction<SkeinRtSubmitNative>>('skein_rt_submit');

      final runtime = NativeRuntime._(
        initFn,
        threadCountFn,
        queueDepthFn,
        shutdownFn,
        submitPtr,
      );
      _cache[resolved] = runtime;
      return runtime;
    } on Object {
      return null;
    }
  }

  /// Starts (or increments refcount on) the shared native thread pool.
  ///
  /// When [threadsOverride] is `0`, thread count is auto-detected from
  /// `SKEIN_NATIVE_THREADS`, cgroup v2/v1 limits, or `available_parallelism()`.
  void init({
    int maxQueue = 1024,
    int threadsOverride = 0,
  }) {
    if (_initialized) return;
    final status = _initFn(maxQueue, threadsOverride);
    if (status != SkeinRuntimeStatus.ok) {
      throw nativeRuntimeStatusToException(status, operation: 'skein_rt_init');
    }
    _initialized = true;
  }

  /// Releases this handle's reference on the shared native thread pool.
  /// When the last reference closes, stops accepting new jobs and optionally
  /// drains accepted jobs before joining worker threads.
  void shutdown({bool drain = true}) {
    if (!_initialized) return;
    _initialized = false;
    final status = _shutdownFn(drain ? 1 : 0);
    if (status != SkeinRuntimeStatus.ok) {
      throw nativeRuntimeStatusToException(
        status,
        operation: 'skein_rt_shutdown',
      );
    }
  }
}
