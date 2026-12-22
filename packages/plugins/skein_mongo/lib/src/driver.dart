import 'package:skein/skein.dart';

import 'config.dart';

/// Port interface implemented by a concrete MongoDB driver adapter (for example
/// `mongo_dart`) or a fake driver in tests.
abstract interface class MongoDriver {
  /// Opens a connection/session using [config].
  Future<MongoConnection> connect(MongoConfig config);
}

/// Logical connection/session returned by a [MongoDriver].
abstract interface class MongoConnection {
  /// Returns a handle for [collectionName].
  MongoCollection collection(String collectionName);

  /// Performs a lightweight liveness/readiness command (for example `ping`).
  Future<void> ping({CancellationToken? cancellationToken, Duration? timeout});

  /// Releases underlying sockets and resources.
  Future<void> close();
}

/// Low-level collection operations implemented by a driver adapter.
abstract interface class MongoCollection {
  /// Returns the first document matching [filter], or `null`.
  Future<Map<String, Object?>?> findOne(
    Map<String, Object?> filter, {
    CancellationToken? cancellationToken,
    Duration? timeout,
  });

  /// Returns up to [limit] documents matching [filter] (skipping [skip]).
  Future<List<Map<String, Object?>>> findMany(
    Map<String, Object?> filter, {
    int limit = 100,
    int skip = 0,
    Map<String, int>? sort,
    CancellationToken? cancellationToken,
    Duration? timeout,
  });

  /// Inserts [document] and returns the inserted document identifier.
  Future<Object?> insertOne(
    Map<String, Object?> document, {
    CancellationToken? cancellationToken,
    Duration? timeout,
  });

  /// Updates the first document matching [filter] using [update] and returns
  /// the number of modified documents.
  Future<int> updateOne(
    Map<String, Object?> filter,
    Map<String, Object?> update, {
    CancellationToken? cancellationToken,
    Duration? timeout,
  });

  /// Deletes the first document matching [filter] and returns the number of
  /// deleted documents.
  Future<int> deleteOne(
    Map<String, Object?> filter, {
    CancellationToken? cancellationToken,
    Duration? timeout,
  });
}
