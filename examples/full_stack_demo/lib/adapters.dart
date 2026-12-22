import 'package:skein/skein.dart';
import 'package:skein_auth/skein_auth.dart';
import 'package:skein_graphql/skein_graphql.dart';
import 'package:skein_mongo/skein_mongo.dart';
import 'package:skein_mysql/skein_mysql.dart';
import 'package:skein_postgres/skein_postgres.dart';

/// Simple static token verifier for demo/testing.
class DemoTokenVerifier implements TokenVerifier {
  const DemoTokenVerifier();

  @override
  Future<AuthPrincipal?> verify(
    String token, {
    CancellationToken? cancellationToken,
  }) async {
    if (token == 'admin-token') {
      return AuthPrincipal(subject: 'u-admin', roles: {'admin', 'user'});
    }
    if (token == 'user-token') {
      return AuthPrincipal(subject: 'u-1', roles: {'user'});
    }
    return null;
  }
}

/// Lightweight local PostgreSQL driver adapter returning compiled SQL metadata
/// without requiring a running Postgres server.
class LocalPostgresDriver implements PostgresDriver {
  @override
  Future<PostgresConnection> open(PostgresPoolConfig config) async =>
      _LocalPostgresConnection();
}

class _LocalPostgresConnection implements PostgresConnection {
  @override
  Future<DbResult> execute(
    SqlQuery query, {
    CancellationToken? cancellationToken,
    Duration? timeout,
  }) async {
    return DbResult(
      rows: [
        {
          'engine': 'postgres',
          'sql': query.sql,
          'params': query.parameters,
        },
      ],
      affectedRows: 1,
    );
  }

  @override
  Future<void> begin() async {}

  @override
  Future<void> commit() async {}

  @override
  Future<void> rollback() async {}

  @override
  Future<void> close() async {}
}

/// Lightweight local MySQL driver adapter returning compiled SQL metadata
/// without requiring a running MySQL server.
class LocalMysqlDriver implements MysqlDriver {
  @override
  Future<MysqlConnection> open(MysqlPoolConfig config) async =>
      _LocalMysqlConnection();
}

class _LocalMysqlConnection implements MysqlConnection {
  @override
  Future<MysqlResult> execute(
    MysqlQuery query, {
    CancellationToken? cancellationToken,
    Duration? timeout,
  }) async {
    return MysqlResult(
      rows: [
        {
          'engine': 'mysql',
          'sql': query.sql,
          'params': query.parameters,
        },
      ],
      affectedRows: 1,
    );
  }

  @override
  Future<void> begin() async {}

  @override
  Future<void> commit() async {}

  @override
  Future<void> rollback() async {}

  @override
  Future<void> close() async {}
}

/// In-memory MongoDB driver adapter supporting basic CRUD for the demo app.
class LocalMongoDriver implements MongoDriver {
  final Map<String, List<Map<String, Object?>>> _collections = {};

  @override
  Future<MongoConnection> connect(MongoConfig config) async =>
      _LocalMongoConnection(_collections);
}

class _LocalMongoConnection implements MongoConnection {
  _LocalMongoConnection(this._collections);

  final Map<String, List<Map<String, Object?>>> _collections;

  @override
  MongoCollection collection(String collectionName) => _LocalMongoCollection(
        _collections.putIfAbsent(collectionName, () => []),
      );

  @override
  Future<void> ping({
    CancellationToken? cancellationToken,
    Duration? timeout,
  }) async {}

  @override
  Future<void> close() async {}
}

class _LocalMongoCollection implements MongoCollection {
  _LocalMongoCollection(this._docs);

  final List<Map<String, Object?>> _docs;

  bool _matches(Map<String, Object?> doc, Map<String, Object?> filter) {
    for (final entry in filter.entries) {
      if (doc[entry.key] != entry.value) return false;
    }
    return true;
  }

  @override
  Future<Map<String, Object?>?> findOne(
    Map<String, Object?> filter, {
    CancellationToken? cancellationToken,
    Duration? timeout,
  }) async {
    for (final doc in _docs) {
      if (_matches(doc, filter)) return Map.of(doc);
    }
    return null;
  }

  @override
  Future<List<Map<String, Object?>>> findMany(
    Map<String, Object?> filter, {
    int limit = 100,
    int skip = 0,
    Map<String, int>? sort,
    CancellationToken? cancellationToken,
    Duration? timeout,
  }) async {
    return _docs
        .where((d) => _matches(d, filter))
        .skip(skip)
        .take(limit)
        .map(Map<String, Object?>.of)
        .toList();
  }

  @override
  Future<Object?> insertOne(
    Map<String, Object?> document, {
    CancellationToken? cancellationToken,
    Duration? timeout,
  }) async {
    final id = document['_id'] ?? 'doc-${_docs.length + 1}';
    _docs.add({...document, '_id': id});
    return id;
  }

  @override
  Future<int> updateOne(
    Map<String, Object?> filter,
    Map<String, Object?> update, {
    CancellationToken? cancellationToken,
    Duration? timeout,
  }) async {
    for (final doc in _docs) {
      if (_matches(doc, filter)) {
        final set = update[r'$set'];
        if (set is Map<String, Object?>) doc.addAll(set);
        return 1;
      }
    }
    return 0;
  }

  @override
  Future<int> deleteOne(
    Map<String, Object?> filter, {
    CancellationToken? cancellationToken,
    Duration? timeout,
  }) async {
    final idx = _docs.indexWhere((d) => _matches(d, filter));
    if (idx == -1) return 0;
    _docs.removeAt(idx);
    return 1;
  }
}

/// Minimal GraphQL executor serving `ping` and `version` fields.
class DemoGraphQLExecutor implements GraphQLExecutor {
  const DemoGraphQLExecutor();

  @override
  Future<GraphQLResult> execute(
    GraphQLRequest request,
    GraphQLContext context,
  ) async {
    final data = <String, Object?>{};
    if (request.query.contains('ping')) {
      data['ping'] = 'pong';
    }
    if (request.query.contains('version')) {
      data['version'] = '1.0.0';
    }
    return GraphQLResult(data: data);
  }
}
