/// Distance / similarity metric used when ranking vector search hits.
enum DistanceMetric {
  /// Cosine similarity in `[-1, 1]` (higher is more similar).
  cosine,

  /// Euclidean (L2) distance in `[0, ∞)` (lower is closer).
  euclidean,

  /// Dot product in `(-∞, ∞)` (higher is more similar).
  dotProduct,
}

/// Validates that [vector] has exact length [dimensions] and contains only
/// finite floating-point numbers (no `NaN` or `Infinity`).
List<double> validateVector(List<double> vector, int dimensions) {
  if (vector.length != dimensions) {
    throw ArgumentError.value(
      vector.length,
      'vector.length',
      'Expected exactly $dimensions dimensions.',
    );
  }
  for (var i = 0; i < vector.length; i++) {
    final value = vector[i];
    if (!value.isFinite) {
      throw ArgumentError.value(
        value,
        'vector[$i]',
        'Vector components must be finite numbers.',
      );
    }
  }
  return List.unmodifiable(vector);
}

/// Validates a flat metadata equality filter (no NUL bytes, scalar values
/// only).
Map<String, Object?> validateMetadataFilter(Map<String, Object?> filter) {
  final out = <String, Object?>{};
  for (final entry in filter.entries) {
    final key = entry.key;
    if (key.isEmpty || key.contains('\u0000') || key.startsWith(r'$')) {
      throw ArgumentError.value(key, 'filter', 'Invalid metadata filter key.');
    }
    final value = entry.value;
    if (value != null && value is! String && value is! num && value is! bool) {
      throw ArgumentError.value(
        value,
        'filter[$key]',
        'Metadata filter values must be scalar (String, num, bool, or null).',
      );
    }
    out[key] = value;
  }
  return Map.unmodifiable(out);
}

/// Immutable vector record stored in a [VectorStore].
class VectorRecord {
  /// Creates a [VectorRecord].
  VectorRecord({
    required this.id,
    required List<double> vector,
    Map<String, Object?> metadata = const {},
  })  : vector = List.unmodifiable(vector),
        metadata = Map.unmodifiable(metadata) {
    if (id.isEmpty) {
      throw ArgumentError.value(id, 'id', 'Must not be empty.');
    }
  }

  /// Unique record identifier.
  final String id;

  /// Embedding vector values.
  final List<double> vector;

  /// Optional JSON-compatible metadata payload.
  final Map<String, Object?> metadata;
}

/// Ranked match returned by [VectorStore.search].
class SearchHit {
  /// Creates a [SearchHit].
  SearchHit({
    required this.id,
    required this.score,
    required this.metric,
    Map<String, Object?> metadata = const {},
  }) : metadata = Map.unmodifiable(metadata);

  /// Matched record identifier.
  final String id;

  /// Metric score: higher is better for [DistanceMetric.cosine] and
  /// [DistanceMetric.dotProduct]; lower is closer for
  /// [DistanceMetric.euclidean].
  final double score;

  /// Explicit metric describing how [score] is interpreted.
  final DistanceMetric metric;

  /// Metadata payload stored with the matched record.
  final Map<String, Object?> metadata;
}
