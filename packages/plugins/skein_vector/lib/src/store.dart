import 'package:skein/skein.dart';

import 'models.dart';

/// Port interface implemented by a concrete vector database adapter (Qdrant,
/// pgvector, Pinecone, etc.) or [InMemoryVectorStore].
abstract interface class VectorStore {
  /// Inserts or replaces [record] in the store.
  Future<void> upsert(
    VectorRecord record, {
    CancellationToken? cancellationToken,
    Duration? timeout,
  });

  /// Returns up to [topK] ranked matches for [queryVector], optionally
  /// filtered by exact scalar equality on [filter].
  Future<List<SearchHit>> search(
    List<double> queryVector, {
    int topK = 10,
    Map<String, Object?> filter = const {},
    CancellationToken? cancellationToken,
    Duration? timeout,
  });

  /// Deletes the record identified by [id], returning `true` if it existed.
  Future<bool> delete(
    String id, {
    CancellationToken? cancellationToken,
    Duration? timeout,
  });

  /// Releases underlying resources.
  Future<void> close();
}
