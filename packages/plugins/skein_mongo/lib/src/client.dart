import 'package:skein/skein.dart';

import 'config.dart';
import 'driver.dart';
import 'errors.dart';
import 'filter.dart';

/// High-level guarded MongoDB client bound to a [MongoConfig] and
/// [MongoDriver].
class MongoClient {
  /// Creates a [MongoClient].
  MongoClient({
    required this.config,
    required MongoDriver driver,
  }) : _driver = driver;

  /// Client configuration.
  final MongoConfig config;

  final MongoDriver _driver;
  MongoConnection? _connection;
  Future<MongoConnection>? _connecting;
  bool _closed = false;

  /// Whether [close] has been called.
  bool get isClosed => _closed;

  /// Opens (if needed) and returns the underlying [MongoConnection].
  Future<MongoConnection> _ensureConnection() async {
    if (_closed) {
      throw const MongoUnavailableException('MongoDB client is closed.');
    }
    final existing = _connection;
    if (existing != null) return existing;

    final inFlight = _connecting;
    if (inFlight != null) return inFlight;

    final future = _driver.connect(config);
    _connecting = future;
    try {
      final conn = await future;
      if (_closed) {
        await conn.close();
        throw const MongoUnavailableException('MongoDB client is closed.');
      }
      _connection = conn;
      return conn;
    } finally {
      _connecting = null;
    }
  }

  /// Returns a guarded collection handle for [name].
  Future<GuardedMongoCollection> collection(String name) async {
    if (name.trim().isEmpty || name.contains('\u0000')) {
      throw ArgumentError.value(name, 'name', 'Invalid collection name.');
    }
    final conn = await _ensureConnection();
    return GuardedMongoCollection(conn.collection(name), config);
  }

  /// Checks MongoDB connectivity for readiness probes.
  Future<HealthCheckResult> ping(CancellationToken token) async {
    if (_closed) {
      return const HealthCheckResult.failed('MongoDB client is closed.');
    }
    try {
      final conn = await _ensureConnection();
      await conn.ping(
        cancellationToken: token,
        timeout: const Duration(seconds: 2),
      );
      return const HealthCheckResult.ok('connected');
    } catch (e) {
      return HealthCheckResult.failed(e.toString());
    }
  }

  /// Closes the underlying connection.
  Future<void> close() async {
    _closed = true;
    final conn = _connection;
    _connection = null;
    if (conn != null) {
      await conn.close();
    }
  }
}

/// Collection wrapper that enforces [MongoConfig] filter sanitization,
/// `maxLimit`, and default `commandTimeout`.
class GuardedMongoCollection {
  /// Creates a [GuardedMongoCollection].
  const GuardedMongoCollection(this._inner, this._config);

  final MongoCollection _inner;
  final MongoConfig _config;

  /// Finds the first document matching a sanitized [filter].
  Future<Map<String, Object?>?> findOne(
    Map<String, Object?> filter, {
    bool allowOperators = true,
    CancellationToken? cancellationToken,
    Duration? timeout,
  }) {
    cancellationToken?.throwIfCancelled();
    final safeFilter = sanitizeMongoFilter(
      filter,
      maxDepth: _config.maxFilterDepth,
      allowOperators: allowOperators,
      allowUnsafeOperators: _config.allowUnsafeOperators,
    );
    return _inner.findOne(
      safeFilter,
      cancellationToken: cancellationToken,
      timeout: timeout ?? _config.commandTimeout,
    );
  }

  /// Finds documents matching a sanitized [filter], capping [limit] at
  /// `config.maxLimit`.
  Future<List<Map<String, Object?>>> findMany(
    Map<String, Object?> filter, {
    int limit = 100,
    int skip = 0,
    Map<String, int>? sort,
    bool allowOperators = true,
    CancellationToken? cancellationToken,
    Duration? timeout,
  }) {
    cancellationToken?.throwIfCancelled();
    if (limit < 1 || limit > _config.maxLimit) {
      throw ArgumentError.value(
        limit,
        'limit',
        'Must be in 1..${_config.maxLimit}.',
      );
    }
    if (skip < 0) {
      throw ArgumentError.value(skip, 'skip', 'Must be >= 0.');
    }
    final safeFilter = sanitizeMongoFilter(
      filter,
      maxDepth: _config.maxFilterDepth,
      allowOperators: allowOperators,
      allowUnsafeOperators: _config.allowUnsafeOperators,
    );
    return _inner.findMany(
      safeFilter,
      limit: limit,
      skip: skip,
      sort: sort,
      cancellationToken: cancellationToken,
      timeout: timeout ?? _config.commandTimeout,
    );
  }

  /// Inserts [document] and returns its identifier.
  Future<Object?> insertOne(
    Map<String, Object?> document, {
    CancellationToken? cancellationToken,
    Duration? timeout,
  }) {
    cancellationToken?.throwIfCancelled();
    return _inner.insertOne(
      document,
      cancellationToken: cancellationToken,
      timeout: timeout ?? _config.commandTimeout,
    );
  }

  /// Updates the first document matching a sanitized [filter].
  Future<int> updateOne(
    Map<String, Object?> filter,
    Map<String, Object?> update, {
    bool allowOperators = true,
    CancellationToken? cancellationToken,
    Duration? timeout,
  }) {
    cancellationToken?.throwIfCancelled();
    final safeFilter = sanitizeMongoFilter(
      filter,
      maxDepth: _config.maxFilterDepth,
      allowOperators: allowOperators,
      allowUnsafeOperators: _config.allowUnsafeOperators,
    );
    final safeUpdate = sanitizeMongoFilter(
      update,
      maxDepth: _config.maxFilterDepth,
      allowOperators: true,
      allowUnsafeOperators: _config.allowUnsafeOperators,
    );
    return _inner.updateOne(
      safeFilter,
      safeUpdate,
      cancellationToken: cancellationToken,
      timeout: timeout ?? _config.commandTimeout,
    );
  }

  /// Deletes the first document matching a sanitized [filter].
  Future<int> deleteOne(
    Map<String, Object?> filter, {
    bool allowOperators = true,
    CancellationToken? cancellationToken,
    Duration? timeout,
  }) {
    cancellationToken?.throwIfCancelled();
    final safeFilter = sanitizeMongoFilter(
      filter,
      maxDepth: _config.maxFilterDepth,
      allowOperators: allowOperators,
      allowUnsafeOperators: _config.allowUnsafeOperators,
    );
    return _inner.deleteOne(
      safeFilter,
      cancellationToken: cancellationToken,
      timeout: timeout ?? _config.commandTimeout,
    );
  }
}
