import 'package:skein/skein.dart';
import 'package:skein_mongo/skein_mongo.dart';
import 'package:skein_testing/skein_testing.dart';
import 'package:test/test.dart';

class _FakeCollection implements MongoCollection {
  _FakeCollection(this.name, this.store);

  final String name;
  final Map<String, List<Map<String, Object?>>> store;

  List<Map<String, Object?>> get _docs =>
      store.putIfAbsent(name, () => <Map<String, Object?>>[]);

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
        .where((doc) => _matches(doc, filter))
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
    final id = document['_id'] ?? _docs.length + 1;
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
        if (set is Map<String, Object?>) {
          doc.addAll(set);
        }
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
    final idx = _docs.indexWhere((doc) => _matches(doc, filter));
    if (idx == -1) return 0;
    _docs.removeAt(idx);
    return 1;
  }
}

class _FakeConnection implements MongoConnection {
  _FakeConnection(this.dbName);

  final String dbName;
  final Map<String, List<Map<String, Object?>>> store = {};
  bool closed = false;

  @override
  MongoCollection collection(String collectionName) =>
      _FakeCollection(collectionName, store);

  @override
  Future<void> ping({
    CancellationToken? cancellationToken,
    Duration? timeout,
  }) async {
    if (closed) throw StateError('closed');
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}

class _FakeDriver implements MongoDriver {
  final List<_FakeConnection> connections = [];

  @override
  Future<MongoConnection> connect(MongoConfig config) async {
    final conn = _FakeConnection(config.database);
    connections.add(conn);
    return conn;
  }
}

MongoConfig _config({
  String db = 'app_db',
  int maxLimit = 50,
  int maxFilterDepth = 4,
}) {
  return MongoConfig(
    host: '127.0.0.1',
    database: db,
    useTls: false,
    maxLimit: maxLimit,
    maxFilterDepth: maxFilterDepth,
  );
}

void main() {
  test('MongoConfig validates bounds and hides credentials in toString', () {
    expect(
      () => MongoConfig(host: '', database: 'db'),
      throwsArgumentError,
    );
    expect(
      () => MongoConfig(host: 'localhost', database: 'db', maxLimit: 0),
      throwsArgumentError,
    );
    final cfg = MongoConfig(
      host: 'mongo.internal',
      database: 'prod',
      username: 'admin',
      password: 'super-secret-password',
    );
    expect(cfg.toString(), isNot(contains('super-secret-password')));
    expect(cfg.toString(), isNot(contains('admin')));
  });

  test('sanitizeMongoFilter blocks unsafe operators and deep nesting', () {
    expect(
      () => sanitizeMongoFilter({r'$where': 'this.x == 1'}),
      throwsA(isA<MongoFilterException>()),
    );
    expect(
      () => sanitizeMongoFilter({
        'nested': {
          r'$function': {'body': 'function() {}'}
        },
      }),
      throwsA(isA<MongoFilterException>()),
    );
    expect(
      () => sanitizeUserFilter({r'$ne': null}),
      throwsA(isA<MongoFilterException>()),
    );
    expect(
      () => sanitizeUserFilter({'profile.role': 'admin'}),
      throwsA(isA<MongoFilterException>()),
    );
    expect(
      () => sanitizeMongoFilter(
        {
          'a': {
            'b': {
              'c': {'d': 1}
            }
          }
        },
        maxDepth: 3,
      ),
      throwsA(isA<MongoFilterException>()),
    );
    final safe = sanitizeMongoFilter({
      'age': {r'$gte': 18}
    });
    expect((safe['age'] as Map)[r'$gte'], 18);
  });

  test('GuardedMongoCollection executes CRUD and enforces maxLimit', () async {
    final driver = _FakeDriver();
    final client = MongoClient(config: _config(maxLimit: 2), driver: driver);
    addTearDown(client.close);

    final users = await client.collection('users');
    await users.insertOne({'_id': 'u1', 'name': 'Alice'});
    await users.insertOne({'_id': 'u2', 'name': 'Bob'});

    final found = await users.findOne({'_id': 'u1'});
    expect(found?['name'], 'Alice');

    final updated = await users.updateOne(
      {'_id': 'u1'},
      {
        r'$set': {'name': 'Alicia'}
      },
    );
    expect(updated, 1);
    expect((await users.findOne({'_id': 'u1'}))?['name'], 'Alicia');

    expect(
      () => users.findMany({}, limit: 3),
      throwsArgumentError,
    );

    final list = await users.findMany({}, limit: 2);
    expect(list.length, 2);

    final deleted = await users.deleteOne({'_id': 'u2'});
    expect(deleted, 1);
  });

  test(
      'SkeinMongoModule isolates two SkeinApp instances and registers readiness',
      () async {
    final d1 = _FakeDriver();
    final d2 = _FakeDriver();

    final app1 = SkeinApp(config: const SkeinConfig(instanceName: 'app1'))
      ..enableHealthEndpoints();
    app1.use(SkeinMongoModule(config: _config(db: 'db1'), driver: d1));
    app1.router.get('/whoami', (req) async {
      final db = req.container.get<MongoClient>().config.database;
      return SkeinResponse.json({'db': db});
    });

    final app2 = SkeinApp(config: const SkeinConfig(instanceName: 'app2'))
      ..enableHealthEndpoints();
    app2.use(SkeinMongoModule(config: _config(db: 'db2'), driver: d2));
    app2.router.get('/whoami', (req) async {
      final db = req.container.get<MongoClient>().config.database;
      return SkeinResponse.json({'db': db});
    });

    final c1 = await SkeinTestClient.start(app1);
    final c2 = await SkeinTestClient.start(app2);
    try {
      expect((await c1.get('/whoami')).jsonMap()['db'], 'db1');
      expect((await c2.get('/whoami')).jsonMap()['db'], 'db2');

      final ready1 = await c1.get('/readyz');
      expect(ready1.statusCode, 200);
      expect(ready1.body, contains('mongo'));

      final ready2 = await c2.get('/readyz');
      expect(ready2.statusCode, 200);
      expect(ready2.body, contains('mongo'));
    } finally {
      await c1.close();
      await c2.close();
    }

    expect(d1.connections.single.closed, isTrue);
    expect(d2.connections.single.closed, isTrue);
  });
}
