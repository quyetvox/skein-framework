import 'dart:async';

import 'package:skein/skein.dart';
import 'package:skein_mysql/skein_mysql.dart';
import 'package:skein_testing/skein_testing.dart';
import 'package:test/test.dart';

class _FakeConnection implements MysqlConnection {
  _FakeConnection(this.id, this.onExecute);

  final int id;
  final Future<MysqlResult> Function(MysqlQuery query) onExecute;
  final List<String> events = [];
  bool closed = false;

  @override
  Future<MysqlResult> execute(
    MysqlQuery query, {
    CancellationToken? cancellationToken,
    Duration? timeout,
  }) {
    cancellationToken?.throwIfCancelled();
    events.add('exec:${query.sql}');
    return onExecute(query);
  }

  @override
  Future<void> begin() async => events.add('begin');

  @override
  Future<void> commit() async => events.add('commit');

  @override
  Future<void> rollback() async => events.add('rollback');

  @override
  Future<void> close() async {
    closed = true;
    events.add('close');
  }
}

class _FakeDriver implements MysqlDriver {
  _FakeDriver([Future<MysqlResult> Function(MysqlQuery query)? onExecute])
      : _onExecute = onExecute ?? ((_) async => const MysqlResult());

  final Future<MysqlResult> Function(MysqlQuery query) _onExecute;
  final List<_FakeConnection> connections = [];

  @override
  Future<MysqlConnection> open(MysqlPoolConfig config) async {
    final conn = _FakeConnection(connections.length + 1, _onExecute);
    connections.add(conn);
    return conn;
  }
}

MysqlPoolConfig _config({
  String db = 'app_db',
  int maxConnections = 2,
  Duration acquireTimeout = const Duration(milliseconds: 80),
}) {
  return MysqlPoolConfig(
    host: '127.0.0.1',
    database: db,
    username: 'root',
    password: 'secret',
    maxConnections: maxConnections,
    acquireTimeout: acquireTimeout,
    useSsl: false,
  );
}

void main() {
  test('MysqlPoolConfig validates port and maxConnections', () {
    expect(
      () => MysqlPoolConfig(
        host: '127.0.0.1',
        port: 0,
        database: 'db',
        username: 'u',
        password: 'p',
      ),
      throwsArgumentError,
    );
    expect(
      () => _config(maxConnections: 0),
      throwsArgumentError,
    );
  });

  test('MysqlPool executes parameterized query and returns lastInsertId',
      () async {
    final driver = _FakeDriver((query) async {
      expect(query.sql, 'INSERT INTO `users` (`email`) VALUES (?)');
      expect(query.parameters, ['a@example.com']);
      return const MysqlResult(affectedRows: 1, lastInsertId: 42);
    });
    final pool = MysqlPool(config: _config(), driver: driver);
    addTearDown(pool.close);

    final res = await pool.execute(
      const MysqlQuery(
        'INSERT INTO `users` (`email`) VALUES (?)',
        parameters: ['a@example.com'],
      ),
    );
    expect(res.affectedRows, 1);
    expect(res.lastInsertId, 42);
    expect(pool.openConnections, 1);
    expect(pool.idleConnections, 1);
    expect(pool.inUseConnections, 0);
  });

  test('transaction commits on success and rolls back on failure', () async {
    final driver = _FakeDriver();
    final pool = MysqlPool(config: _config(maxConnections: 1), driver: driver);
    addTearDown(pool.close);

    final ok = await pool.transaction((tx) async {
      await tx
          .execute(const MysqlQuery('UPDATE `a` SET `v` = ?', parameters: [1]));
      return 'done';
    });
    expect(ok, 'done');
    expect(driver.connections.single.events,
        containsAllInOrder(['begin', 'exec:UPDATE `a` SET `v` = ?', 'commit']));

    await expectLater(
      pool.transaction((tx) async {
        await tx.execute(const MysqlQuery('DELETE FROM `a`'));
        throw StateError('boom');
      }),
      throwsStateError,
    );
    expect(driver.connections.single.events.last, 'rollback');
  });

  test('pool exhaustion throws MysqlPoolExhaustedException (503)', () async {
    final blocker = Completer<MysqlResult>();
    final driver = _FakeDriver((_) => blocker.future);
    final pool = MysqlPool(
      config: _config(
        maxConnections: 1,
        acquireTimeout: const Duration(milliseconds: 50),
      ),
      driver: driver,
    );
    addTearDown(pool.close);

    final first = pool.execute(const MysqlQuery('SELECT 1'));
    await expectLater(
      pool.execute(const MysqlQuery('SELECT 2')),
      throwsA(
        isA<MysqlPoolExhaustedException>()
            .having((e) => e.statusCode, 'status', 503),
      ),
    );

    blocker.complete(const MysqlResult());
    await first;
  });

  test('waiter respects cancellation token', () async {
    final blocker = Completer<MysqlResult>();
    final driver = _FakeDriver((_) => blocker.future);
    final pool = MysqlPool(
      config: _config(
        maxConnections: 1,
        acquireTimeout: const Duration(seconds: 5),
      ),
      driver: driver,
    );
    addTearDown(pool.close);

    final first = pool.execute(const MysqlQuery('SELECT 1'));
    final cts = CancellationTokenSource();
    final secondFuture = pool.execute(
      const MysqlQuery('SELECT 2'),
      cancellationToken: cts.token,
    );
    cts.cancel(CancellationReason.clientDisconnected);

    await expectLater(
        secondFuture, throwsA(isA<OperationCancelledException>()));
    blocker.complete(const MysqlResult());
    await first;
  });

  test(
      'SkeinMysqlModule isolates two SkeinApp instances and registers readiness',
      () async {
    final d1 = _FakeDriver((_) async => const MysqlResult(rows: [
          {'db': 'one'}
        ]));
    final d2 = _FakeDriver((_) async => const MysqlResult(rows: [
          {'db': 'two'}
        ]));

    final app1 = SkeinApp(config: const SkeinConfig(instanceName: 'app1'))
      ..enableHealthEndpoints();
    app1.use(SkeinMysqlModule(config: _config(db: 'one'), driver: d1));
    app1.router.get('/db', (req) async {
      final res = await req.container
          .get<MysqlPool>()
          .execute(const MysqlQuery('SELECT DATABASE() AS `db`'));
      return SkeinResponse.json(res.rows.first);
    });

    final app2 = SkeinApp(config: const SkeinConfig(instanceName: 'app2'))
      ..enableHealthEndpoints();
    app2.use(SkeinMysqlModule(config: _config(db: 'two'), driver: d2));
    app2.router.get('/db', (req) async {
      final res = await req.container
          .get<MysqlPool>()
          .execute(const MysqlQuery('SELECT DATABASE() AS `db`'));
      return SkeinResponse.json(res.rows.first);
    });

    final client1 = await SkeinTestClient.start(app1);
    final client2 = await SkeinTestClient.start(app2);

    try {
      final r1 = await client1.get('/db');
      final r2 = await client2.get('/db');
      expect((r1.json() as Map<String, Object?>)['db'], 'one');
      expect((r2.json() as Map<String, Object?>)['db'], 'two');

      final ready1 = await client1.get('/readyz');
      expect(ready1.statusCode, 200);
      expect(ready1.body, contains('mysql'));
    } finally {
      await client1.close();
      await client2.close();
    }

    expect(d1.connections.single.closed, isTrue);
    expect(d2.connections.single.closed, isTrue);
  });

  test('executeBuilt accepts MySQL BuiltSql and rejects wrong dialect',
      () async {
    MysqlQuery? captured;
    final driver = _FakeDriver((query) async {
      captured = query;
      return const MysqlResult(rows: [
        {'id': 7}
      ]);
    });
    final pool = MysqlPool(config: _config(), driver: driver);
    addTearDown(pool.close);

    final built = QueryBuilder.select('users', dialect: SqlDialect.mysql)
        .columns(['id'])
        .where('email', '=', 'a@example.com')
        .build();

    final res = await pool.executeBuilt(built);
    expect(res.rows.single['id'], 7);
    expect(
      captured!.sql,
      'SELECT `id` FROM `users` WHERE `email` = ?',
    );
    expect(captured!.parameters, ['a@example.com']);

    final pgBuilt = QueryBuilder.select('users', dialect: SqlDialect.postgres)
        .where('id', '=', 1)
        .build();
    expect(
      () => MysqlQuery.fromBuilt(pgBuilt),
      throwsArgumentError,
    );
    await expectLater(
      pool.transaction((tx) => tx.executeBuilt(pgBuilt)),
      throwsArgumentError,
    );
  });
}
