import 'models.dart';

/// Configuration for [VectorStore] implementations and [SkeinVectorModule].
class VectorConfig {
  /// Creates a [VectorConfig] with explicit dimension and query bounds.
  VectorConfig({
    required this.dimensions,
    this.distanceMetric = DistanceMetric.cosine,
    this.maxTopK = 100,
    this.maxRecords = 50000,
    this.timeout = const Duration(seconds: 10),
  }) {
    if (dimensions < 1) {
      throw ArgumentError.value(dimensions, 'dimensions', 'Must be >= 1.');
    }
    if (maxTopK < 1) {
      throw ArgumentError.value(maxTopK, 'maxTopK', 'Must be >= 1.');
    }
    if (maxRecords < 1) {
      throw ArgumentError.value(maxRecords, 'maxRecords', 'Must be >= 1.');
    }
    if (timeout <= Duration.zero) {
      throw ArgumentError.value(timeout, 'timeout', 'Must be positive.');
    }
  }

  /// Fixed embedding vector length enforced on all upserts and queries.
  final int dimensions;

  /// Similarity/distance metric used for ranking.
  final DistanceMetric distanceMetric;

  /// Hard upper bound for `topK` in `search`.
  final int maxTopK;

  /// Upper bound on records kept by [InMemoryVectorStore].
  final int maxRecords;

  /// Default timeout for store operations.
  final Duration timeout;
}
