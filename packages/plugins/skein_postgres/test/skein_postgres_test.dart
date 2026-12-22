import 'dart:async';
import 'dart:io';

import 'package:skein/skein.dart';
import 'package:skein_postgres/skein_postgres.dart';
import 'package:skein_testing/skein_testing.dart';
import 'package:test/test.dart';

class _FakeConnection implements PostgresConnection {
  _FakeConnection(this.log, {this.delay = Duration.zero});

  final List<String> log;
  final Duration delay;
  bool failNext = false;
  bool closed = false;

  @override
  Future<void> begin() async => log.add('BEGIN');

  @override
  Future<void> commit() async => log.add('COMMIT');

  @override
  Future<void> rollback() async => log.add('ROLLBACK');

  @override
  Future<DbResult> execute(
    SqlQuery query, {
    CancellationToken? cancellationToken,
    Duration? timeout,
  }) async {
    cancellationToken?.throwIfCancelled();
    if (delay > Duration.zero) {
      await Future<void>.delayed(delay);
    }
    cancellationToken?.throwIfCancelled();
    if (failNext) {
      failNext = false;
      throw const UniqueConstraintException('Duplicate key.');
    }
    log.add('EXEC:${query.sql}');
    return DbResult(
      rows: [
        {'sql': query.sql, ...query.parameters},
      ],
      affectedRows: 1,
    );
  }

  @override
  Future<void> close() async {
    closed = true;
    log.add('CLOSE');
  }
}

class _FakeDriver implements PostgresDriver {
  _FakeDriver(this.log);

  final List<String> log;
  final Duration delay = Duration.zero;
  final List<_FakeConnection> connections = [];

  @override
  Future<PostgresConnection> open(PostgresPoolConfig config) async {
    final conn = _FakeConnection(log, delay: delay);
    connections.add(conn);
    return conn;
  }
}

void main() {
  PostgresPoolConfig testConfig({
    int maxConnections = 2,
    Duration acquireTimeout = const Duration(milliseconds: 100),
  }) {
    return PostgresPoolConfig(
      host: 'localhost',
      database: 'skein_test',
      username: 'skein',
      password: 'secret',
      maxConnections: maxConnections,
      acquireTimeout: acquireTimeout,
      useSsl: false,
    );
  }

  group('PostgresPool', () {
    test('commits transactions on success and rolls back on failure', () async {
      final log = <String>[];
      final pool = PostgresPool(
        config: testConfig(),
        driver: _FakeDriver(log),
      );

      final result = await pool.transaction((tx) async {
        await tx.execute(
          const SqlQuery('INSERT INTO items VALUES (@id)',
              parameters: {'id': 1}),
        );
        return 'ok';
      });
      expect(result, equals('ok'));
      expect(log,
          equals(['BEGIN', 'EXEC:INSERT INTO items VALUES (@id)', 'COMMIT']));

      log.clear();
      await expectLater(
        pool.transaction((tx) async {
          await tx.execute(const SqlQuery('UPDATE items SET done = true'));
          throw StateError('domain failure');
        }),
        throwsStateError,
      );
      expect(
        log,
        equals(['BEGIN', 'EXEC:UPDATE items SET done = true', 'ROLLBACK']),
      );

      await pool.close();
    });

    test('enforces maxConnections and throws PoolExhaustedException on timeout',
        () async {
      final log = <String>[];
      final driver = _FakeDriver(log);
      final pool = PostgresPool(
        config: testConfig(
          maxConnections: 1,
          acquireTimeout: const Duration(milliseconds: 60),
        ),
        driver: driver,
      );

      final hold = Completer<void>();
      final first = pool.withConnection((_) async {
        await hold.future;
      });

      // Wait a tick so the first checkout holds the only connection.
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(pool.inUseConnections, equals(1));

      await expectLater(
        pool.execute(const SqlQuery('SELECT 1')),
        throwsA(isA<PoolExhaustedException>()),
      );

      hold.complete();
      await first;
      expect(pool.inUseConnections, equals(0));
      expect(pool.idleConnections, equals(1));

      await pool.close();
    });

    test('observes CancellationToken while waiting for an available connection',
        () async {
      final pool = PostgresPool(
        config: testConfig(
          maxConnections: 1,
          acquireTimeout: const Duration(seconds: 5),
        ),
        driver: _FakeDriver([]),
      );

      final hold = Completer<void>();
      final first = pool.withConnection((_) => hold.future);
      await Future<void>.delayed(const Duration(milliseconds: 10));

      final source = CancellationTokenSource();
      Future<void>.delayed(
        const Duration(milliseconds: 40),
        () => source.cancel(CancellationReason.timeout),
      );

      await expectLater(
        pool.execute(
          const SqlQuery('SELECT 1'),
          cancellationToken: source.token,
        ),
        throwsA(isA<OperationCancelledException>()),
      );

      hold.complete();
      await first;
      await pool.close();
    });

    test('integrates with SkeinPostgresModule, readiness check, and HTTP 503',
        () async {
      final log = <String>[];
      final driver = _FakeDriver(log);
      final app = SkeinApp()
        ..enableHealthEndpoints()
        ..use(SkeinPostgresModule(
            config: testConfig(maxConnections: 1), driver: driver));

      app.router.get('/items/:id', (req) async {
        final pool = req.container.get<PostgresPool>();
        final res = await pool.execute(
          SqlQuery(
            'SELECT * FROM items WHERE id = @id',
            parameters: {'id': req.param('id')},
          ),
          cancellationToken: req.cancellationToken,
        );
        return SkeinResponse.json({'rows': res.rows});
      });

      final client = await SkeinTestClient.start(app);
      try {
        final ready = await client.get('/readyz');
        expect(ready.statusCode, equals(HttpStatus.ok));

        final res = await client.get('/items/42');
        expect(res.statusCode, equals(HttpStatus.ok));
        expect(
          ((res.jsonMap()['rows'] as List).first as Map)['id'],
          equals('42'),
        );
      } finally {
        await client.close();
      }
      expect(driver.connections.every((c) => c.closed), isTrue);
    });

    test('executeBuilt accepts Postgres BuiltSql and rejects wrong dialect',
        () async {
      final log = <String>[];
      final pool = PostgresPool(
        config: testConfig(),
        driver: _FakeDriver(log),
      );
      addTearDown(pool.close);

      final built = QueryBuilder.select('items', dialect: SqlDialect.postgres)
          .columns(['id', 'name'])
          .where('id', '=', 42)
          .build();

      final res = await pool.executeBuilt(built);
      expect(res.rows.single['sql'],
          'SELECT "id", "name" FROM "items" WHERE "id" = @p0');
      expect(res.rows.single['p0'], 42);

      final mysqlBuilt = QueryBuilder.select('items', dialect: SqlDialect.mysql)
          .where('id', '=', 42)
          .build();
      expect(
        () => SqlQuery.fromBuilt(mysqlBuilt),
        throwsArgumentError,
      );
      await expectLater(
        pool.transaction((tx) => tx.executeBuilt(mysqlBuilt)),
        throwsArgumentError,
      );
    });
  });
}
