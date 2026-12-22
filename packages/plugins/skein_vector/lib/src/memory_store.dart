import 'dart:math' as math;

import 'package:skein/skein.dart';

import 'config.dart';
import 'models.dart';
import 'store.dart';

/// Bounded in-memory [VectorStore] intended for local development and unit
/// tests.
class InMemoryVectorStore implements VectorStore {
  /// Creates an [InMemoryVectorStore] governed by [config].
  InMemoryVectorStore(this.config);

  /// Store configuration.
  final VectorConfig config;

  final Map<String, VectorRecord> _records = {};
  bool _closed = false;

  /// Current number of stored records.
  int get length => _records.length;

  @override
  Future<void> upsert(
    VectorRecord record, {
    CancellationToken? cancellationToken,
    Duration? timeout,
  }) async {
    _ensureOpen();
    cancellationToken?.throwIfCancelled();
    final safeVec = validateVector(record.vector, config.dimensions);
    if (!_records.containsKey(record.id) &&
        _records.length >= config.maxRecords) {
      throw StateError(
        'InMemoryVectorStore capacity reached (${config.maxRecords}).',
      );
    }
    _records[record.id] = VectorRecord(
      id: record.id,
      vector: safeVec,
      metadata: record.metadata,
    );
  }

  @override
  Future<List<SearchHit>> search(
    List<double> queryVector, {
    int topK = 10,
    Map<String, Object?> filter = const {},
    CancellationToken? cancellationToken,
    Duration? timeout,
  }) async {
    _ensureOpen();
    cancellationToken?.throwIfCancelled();
    if (topK < 1 || topK > config.maxTopK) {
      throw ArgumentError.value(
        topK,
        'topK',
        'Must be in 1..${config.maxTopK}.',
      );
    }
    final safeQuery = validateVector(queryVector, config.dimensions);
    final safeFilter = validateMetadataFilter(filter);

    final hits = <SearchHit>[];
    for (final record in _records.values) {
      if (!_matches(record.metadata, safeFilter)) continue;
      final score = _score(safeQuery, record.vector, config.distanceMetric);
      hits.add(
        SearchHit(
          id: record.id,
          score: score,
          metric: config.distanceMetric,
          metadata: record.metadata,
        ),
      );
    }

    hits.sort((a, b) => switch (config.distanceMetric) {
          DistanceMetric.euclidean => a.score.compareTo(b.score),
          DistanceMetric.cosine ||
          DistanceMetric.dotProduct =>
            b.score.compareTo(a.score),
        });

    if (hits.length > topK) {
      return hits.sublist(0, topK);
    }
    return hits;
  }

  @override
  Future<bool> delete(
    String id, {
    CancellationToken? cancellationToken,
    Duration? timeout,
  }) async {
    _ensureOpen();
    cancellationToken?.throwIfCancelled();
    return _records.remove(id) != null;
  }

  @override
  Future<void> close() async {
    _closed = true;
    _records.clear();
  }

  void _ensureOpen() {
    if (_closed) {
      throw StateError('InMemoryVectorStore is closed.');
    }
  }

  bool _matches(
    Map<String, Object?> metadata,
    Map<String, Object?> filter,
  ) {
    for (final entry in filter.entries) {
      if (metadata[entry.key] != entry.value) return false;
    }
    return true;
  }

  double _score(List<double> a, List<double> b, DistanceMetric metric) {
    switch (metric) {
      case DistanceMetric.dotProduct:
        var dot = 0.0;
        for (var i = 0; i < a.length; i++) {
          dot += a[i] * b[i];
        }
        return dot;
      case DistanceMetric.euclidean:
        var sum = 0.0;
        for (var i = 0; i < a.length; i++) {
          final d = a[i] - b[i];
          sum += d * d;
        }
        return math.sqrt(sum);
      case DistanceMetric.cosine:
        var dot = 0.0;
        var normA = 0.0;
        var normB = 0.0;
        for (var i = 0; i < a.length; i++) {
          dot += a[i] * b[i];
          normA += a[i] * a[i];
          normB += b[i] * b[i];
        }
        final denom = math.sqrt(normA) * math.sqrt(normB);
        if (denom == 0.0) return 0.0;
        return dot / denom;
    }
  }
}
