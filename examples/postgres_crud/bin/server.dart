import 'dart:io';

import 'package:skein/skein.dart';
import 'package:skein_postgres/skein_postgres.dart';

/// In-memory stand-in driver so the example runs locally without a live
/// PostgreSQL server; swap with a `package:postgres` driver adapter in
/// production deployments.
class InMemoryOrdersDriver implements PostgresDriver {
  final Map<String, Map<String, Object?>> _orders = {};

  @override
  Future<PostgresConnection> open(PostgresPoolConfig config) async {
    return _InMemoryOrdersConnection(_orders);
  }
}

class _InMemoryOrdersConnection implements PostgresConnection {
  _InMemoryOrdersConnection(this._orders);

  final Map<String, Map<String, Object?>> _orders;

  @override
  Future<void> begin() async {}

  @override
  Future<void> commit() async {}

  @override
  Future<void> rollback() async {}

  @override
  Future<void> close() async {}

  @override
  Future<DbResult> execute(
    SqlQuery query, {
    CancellationToken? cancellationToken,
    Duration? timeout,
  }) async {
    cancellationToken?.throwIfCancelled();
    if (query.sql == 'SELECT 1') {
      return const DbResult(rows: [
        {'ok': 1}
      ]);
    }
    if (query.sql.startsWith('INSERT INTO orders')) {
      final id = query.parameters['id'] as String;
      if (_orders.containsKey(id)) {
        throw const UniqueConstraintException('Order ID already exists.');
      }
      final row = {
        'id': id,
        'customer': query.parameters['customer'],
        'total_cents': query.parameters['total_cents'],
      };
      _orders[id] = row;
      return DbResult(rows: [row], affectedRows: 1);
    }
    if (query.sql.startsWith('SELECT * FROM orders WHERE id')) {
      final row = _orders[query.parameters['id'] as String];
      return DbResult(rows: row == null ? const [] : [row]);
    }
    return DbResult(rows: _orders.values.toList());
  }
}

class OrdersModule extends SkeinModule {
  @override
  String get name => 'orders';

  @override
  List<String> get dependsOn => const ['skein_postgres'];

  @override
  void boot(SkeinApp app) {
    app.router.group('/orders', (group) {
      group.get('/', (req) async {
        final pool = req.container.get<PostgresPool>();
        final res = await pool.execute(
          const SqlQuery('SELECT * FROM orders'),
          cancellationToken: req.cancellationToken,
        );
        return SkeinResponse.json({'items': res.rows});
      });

      group.post('/', (req) async {
        final body = await req.readJson();
        if (body is! Map<String, Object?>) {
          throw const BadRequestException('Expected JSON object.');
        }
        final id = (body['id'] as String?)?.trim() ?? '';
        final customer = (body['customer'] as String?)?.trim() ?? '';
        final totalCents = body['total_cents'];
        if (id.isEmpty || customer.isEmpty || totalCents is! int) {
          throw ValidationException({
            if (id.isEmpty) 'id': ['required'],
            if (customer.isEmpty) 'customer': ['required'],
            if (totalCents is! int) 'total_cents': ['must be an integer'],
          });
        }

        final pool = req.container.get<PostgresPool>();
        final created = await pool.transaction(
          (tx) => tx.execute(
            SqlQuery(
              'INSERT INTO orders (id, customer, total_cents) '
              'VALUES (@id, @customer, @total_cents)',
              parameters: {
                'id': id,
                'customer': customer,
                'total_cents': totalCents,
              },
            ),
            cancellationToken: req.cancellationToken,
          ),
          cancellationToken: req.cancellationToken,
        );
        return SkeinResponse.json(
          created.rows.first,
          statusCode: HttpStatus.created,
        );
      });

      group.get('/:id', (req) async {
        final pool = req.container.get<PostgresPool>();
        final res = await pool.execute(
          SqlQuery(
            'SELECT * FROM orders WHERE id = @id',
            parameters: {'id': req.param('id')},
          ),
          cancellationToken: req.cancellationToken,
        );
        if (res.rows.isEmpty) {
          throw const NotFoundException('Order not found.');
        }
        return SkeinResponse.json(res.rows.first);
      });
    });
  }
}

Future<void> main() async {
  final app = SkeinApp(
    config: const SkeinConfig(instanceName: 'postgres-crud'),
    logger: JsonConsoleLogger(),
  )
    ..enableHealthEndpoints()
    ..use(
      SkeinPostgresModule(
        config: PostgresPoolConfig(
          host: 'localhost',
          database: 'orders',
          username: 'postgres',
          password: 'dev',
          maxConnections: 5,
          useSsl: false,
        ),
        driver: InMemoryOrdersDriver(),
      ),
    )
    ..use(OrdersModule());

  final server = await app.start(port: 8080);
  app.listenForShutdownSignals(onShutdownComplete: () => exit(0));
  stdout.writeln(
    'postgres_crud listening on http://${server.address.host}:${server.port}',
  );
}
