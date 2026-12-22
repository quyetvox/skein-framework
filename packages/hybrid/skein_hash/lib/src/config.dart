/// Per-application configuration for [HashPlugin].
class HashConfig {
  /// Creates a [HashConfig] with safe iteration limits.
  const HashConfig({
    this.defaultIterations = 10000,
    this.maxIterations = 500000,
    this.maxInputBytes = 32 * 1024 * 1024,
  });

  /// Default PBKDF2 iteration count when omitted by the caller.
  final int defaultIterations;

  /// Hard upper cap on PBKDF2 iterations to prevent CPU exhaustion.
  final int maxIterations;

  /// Hard upper cap on input payload bytes accepted for hashing.
  final int maxInputBytes;
}
