/// Configuration for [SkeinSqliteModule] and [SqliteDatabase].
class SqliteConfig {
  /// Creates a [SqliteConfig].
  SqliteConfig({
    required this.path,
    this.busyTimeoutMs = 5000,
    this.enableWal = true,
  }) {
    if (path.trim().isEmpty) {
      throw ArgumentError.value(path, 'path', 'Must not be empty.');
    }
    if (busyTimeoutMs < 0) {
      throw ArgumentError.value(
          busyTimeoutMs, 'busyTimeoutMs', 'Must be >= 0.');
    }
  }

  /// Filesystem path to the `.db` file (or `:memory:` for drivers that support
  /// persistent in-process connections).
  final String path;

  /// SQLite `busy_timeout` in milliseconds.
  final int busyTimeoutMs;

  /// Enables `PRAGMA journal_mode=WAL` for better read/write concurrency.
  final bool enableWal;
}
