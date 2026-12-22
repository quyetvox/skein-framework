import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:skein/skein.dart';
import 'package:skein_auth/skein_auth.dart';
import 'package:skein_cache/skein_cache.dart';
import 'package:skein_graphql/skein_graphql.dart';
import 'package:skein_idempotency/skein_idempotency.dart';
import 'package:skein_jobs/skein_jobs.dart';
import 'package:skein_mail/skein_mail.dart';
import 'package:skein_metrics/skein_metrics.dart';
import 'package:skein_mongo/skein_mongo.dart';
import 'package:skein_mysql/skein_mysql.dart';
import 'package:skein_openapi/skein_openapi.dart';
import 'package:skein_postgres/skein_postgres.dart';
import 'package:skein_rate_limit/skein_rate_limit.dart';
import 'package:skein_scheduler/skein_scheduler.dart';
import 'package:skein_sqlite/skein_sqlite.dart';
import 'package:skein_sse/skein_sse.dart';
import 'package:skein_storage/skein_storage.dart';
import 'package:skein_validate/skein_validate.dart';
import 'package:skein_vector/skein_vector.dart';
import 'package:skein_webhook/skein_webhook.dart';
import 'package:skein_ws/skein_ws.dart';

import 'adapters.dart';

/// Builds an end-to-end [SkeinApp] wiring every Skein plugin and library:
/// - Real on-disk adapters: `Sqlite3CliDriver` (`skein_sqlite`) and
///   `LocalDiskStorage` (`skein_storage`).
/// - Working local adapters for Postgres, MySQL, Mongo, Vector, GraphQL, Auth,
///   RateLimit, Metrics, WS, SSE, Jobs, Scheduler, Mail, Cache, Idempotency,
///   OpenAPI, Validate, QueryBuilder, and Webhook.
Future<SkeinApp> buildFullStackApp({
  required Directory dataDir,
  String webhookSecret = 'demo-webhook-secret',
}) async {
  await dataDir.create(recursive: true);

  final verifier = const DemoTokenVerifier();
  final rateLimiter = RateLimiter(
    limit: 100,
    window: const Duration(minutes: 1),
  );
  final idempotency = SkeinIdempotencyModule();
  final wsModule = WebSocketModule();
  final jobsModule = JobsModule(
    config: JobConfig(pollInterval: const Duration(milliseconds: 50)),
  );
  final schedulerModule = SchedulerModule();
  final mailSender = InMemoryMailSender();
  final mailModule = MailModule(
    sender: mailSender,
    config: MailConfig(),
  );
  final fromAddress = MailAddress('noreply@example.com');
  final sqliteModule = SkeinSqliteModule(
    config: SqliteConfig(path: '${dataDir.path}/demo.db'),
  );
  final storage = LocalDiskStorage(
    Directory('${dataDir.path}/uploads'),
    maxFileBytes: 1024 * 1024,
    allowedContentTypes: {'text/plain', 'application/octet-stream'},
  );
  final vectorStore = InMemoryVectorStore(
    VectorConfig(dimensions: 3, distanceMetric: DistanceMetric.cosine),
  );
  final openApiDoc = OpenApiDocument(
    title: 'Skein Full-Stack Demo API',
    version: '1.0.0',
    enableBearerAuth: true,
  )
    ..get('/healthz', summary: 'Liveness probe', tags: ['ops'])
    ..get('/readyz', summary: 'Readiness probe', tags: ['ops'])
    ..get('/metrics', summary: 'Prometheus metrics', tags: ['ops'])
    ..get('/me', summary: 'Current user', tags: ['auth'], requiresAuth: true)
    ..post('/sqlite/notes', summary: 'Create note in SQLite', tags: ['sqlite'])
    ..get('/sqlite/notes', summary: 'List notes from SQLite', tags: ['sqlite'])
    ..post('/orders', summary: 'Idempotent order create', tags: ['orders'])
    ..get('/cache/stats', summary: 'Cached computation', tags: ['cache'])
    ..post('/files/:name', summary: 'Upload file to disk', tags: ['storage'])
    ..get('/files/:name', summary: 'Read file from disk', tags: ['storage'])
    ..post('/mongo/docs', summary: 'Insert Mongo doc', tags: ['mongo'])
    ..get('/mongo/docs/:id', summary: 'Get Mongo doc', tags: ['mongo'])
    ..post('/vectors/search',
        summary: 'Vector similarity search', tags: ['vector'])
    ..post('/graphql', summary: 'GraphQL endpoint', tags: ['graphql'])
    ..post('/jobs/welcome',
        summary: 'Enqueue welcome email job', tags: ['jobs'])
    ..post('/webhooks/incoming',
        summary: 'Verify HMAC webhook', tags: ['webhook'])
    ..get('/events', summary: 'SSE event stream', tags: ['realtime'])
    ..get('/ws', summary: 'WebSocket echo', tags: ['realtime']);

  final app = SkeinApp(
    config: const SkeinConfig(instanceName: 'full_stack_demo'),
  )..enableHealthEndpoints();

  // Track scheduler ticks and completed jobs for assertions.
  var scheduledTicks = 0;
  final processedJobs = <String>[];

  // Register modules.
  app
    ..use(MetricsModule())
    ..use(SkeinOpenApiModule(document: openApiDoc))
    ..use(SkeinCacheModule())
    ..use(idempotency)
    ..use(wsModule)
    ..use(jobsModule)
    ..use(schedulerModule)
    ..use(mailModule)
    ..use(sqliteModule)
    ..use(SkeinStorageModule(storage: storage))
    ..use(SkeinVectorModule(store: vectorStore))
    ..use(
      SkeinPostgresModule(
        config: PostgresPoolConfig(
          host: '127.0.0.1',
          database: 'demo_pg',
          username: 'demo',
          password: 'secret',
          useSsl: false,
        ),
        driver: LocalPostgresDriver(),
      ),
    )
    ..use(
      SkeinMysqlModule(
        config: MysqlPoolConfig(
          host: '127.0.0.1',
          database: 'demo_mysql',
          username: 'demo',
          password: 'secret',
          useSsl: false,
        ),
        driver: LocalMysqlDriver(),
      ),
    )
    ..use(
      SkeinMongoModule(
        config: MongoConfig(
          host: '127.0.0.1',
          database: 'demo_mongo',
          useTls: false,
        ),
        driver: LocalMongoDriver(),
      ),
    )
    ..use(
      SkeinGraphQLModule(
        executor: const DemoGraphQLExecutor(),
      ),
    );

  // Global middlewares: rate limiting + idempotency.
  app
    ..useMiddleware(rateLimiter.middleware)
    ..useMiddleware(idempotencyMiddleware(store: idempotency.store));

  // Register background job handler & scheduler task.
  jobsModule.runner.register('send_welcome', (job, _) async {
    final to = job.decodePayload()['to'] as String;
    await mailModule.service.send(
      MailMessage(
        from: fromAddress,
        to: [MailAddress(to)],
        subject: 'Welcome',
        text: 'Hello from Skein!',
      ),
    );
    processedJobs.add(to);
  });
  schedulerModule.scheduler.addInterval(
    'heartbeat',
    const Duration(milliseconds: 80),
    (_) async => scheduledTicks++,
  );

  // Initialize real SQLite schema on disk before the server boots.
  final initDb = SqliteDatabase(
    config: sqliteModule.config,
    driver: const Sqlite3CliDriver(),
  );
  await initDb.execute(
    const SqliteQuery(
      'CREATE TABLE IF NOT EXISTS notes (id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT NOT NULL)',
    ),
  );
  await initDb.close();

  // Pre-load vector store entries.
  await vectorStore.upsert(
    VectorRecord(id: 'dart', vector: [1, 0, 0], metadata: {'lang': 'dart'}),
  );
  await vectorStore.upsert(
    VectorRecord(id: 'rust', vector: [0.8, 0.2, 0], metadata: {'lang': 'rust'}),
  );
  await vectorStore.upsert(
    VectorRecord(id: 'sql', vector: [0, 0, 1], metadata: {'lang': 'sql'}),
  );

  // Expose runtime diagnostics for testing scheduler/jobs/mail.
  app.router.get('/status', (req) async {
    return SkeinResponse.json({
      'scheduledTicks': scheduledTicks,
      'processedJobs': processedJobs,
      'sentMails': mailSender.sent.length,
    });
  });

  // 1. Auth & RBAC (`skein_auth`)
  app.router.get(
    '/me',
    (req) async {
      final p = req.requirePrincipal();
      return SkeinResponse.json(
          {'subject': p.subject, 'roles': p.roles.toList()});
    },
    middleware: [requireAuth(verifier)],
  );
  app.router.get(
    '/admin',
    (req) async => SkeinResponse.json({'ok': true}),
    middleware: [
      requireAuth(verifier),
      requireAnyRole({'admin'})
    ],
  );

  // 2. Real SQLite + QueryBuilder (`skein_sqlite` + `skein_query_builder` + `skein_validate`)
  final noteSchema = Schema.object({
    'title': Schema.string().min(2).max(100),
  });
  app.router.post('/sqlite/notes', (req) async {
    final body = await req.readJson();
    final result = noteSchema.validate(body);
    if (!result.isValid) {
      return SkeinResponse.json(
        {'errors': result.issues.map((e) => e.toJson()).toList()},
        statusCode: 400,
      );
    }
    final title = (result.value as Map<String, Object?>)['title'] as String;
    final built = QueryBuilder.insert(
      'notes',
      {'title': title},
      dialect: SqlDialect.sqlite,
    ).build();
    final inserted =
        await req.container.get<SqliteDatabase>().executeBuilt(built);
    return SkeinResponse.json(
      {'id': inserted.lastInsertId, 'title': title},
      statusCode: 201,
    );
  });
  app.router.get('/sqlite/notes', (req) async {
    final built = QueryBuilder.select('notes', dialect: SqlDialect.sqlite)
        .columns(['id', 'title'])
        .orderBy('id')
        .build();
    final res = await req.container.get<SqliteDatabase>().executeBuilt(built);
    return SkeinResponse.json({'notes': res.rows});
  });

  // 3. Postgres & MySQL with QueryBuilder (`skein_postgres`, `skein_mysql`)
  app.router.get('/sql/dialects', (req) async {
    final pg = await req.container.get<PostgresPool>().executeBuilt(
          QueryBuilder.select('users', dialect: SqlDialect.postgres)
              .columns(['id', 'email'])
              .where('active', '=', true)
              .build(),
        );
    final mysql = await req.container.get<MysqlPool>().executeBuilt(
          QueryBuilder.select('users', dialect: SqlDialect.mysql)
              .columns(['id', 'email'])
              .where('active', '=', true)
              .build(),
        );
    return SkeinResponse.json({
      'postgres': pg.rows.first,
      'mysql': mysql.rows.first,
    });
  });

  // 4. MongoDB (`skein_mongo`)
  app.router.post('/mongo/docs', (req) async {
    final body = await req.readJson() as Map<String, Object?>;
    final col = await req.container.get<MongoClient>().collection('docs');
    final id = await col.insertOne(body);
    return SkeinResponse.json({'id': id}, statusCode: 201);
  });
  app.router.get('/mongo/docs/:id', (req) async {
    final col = await req.container.get<MongoClient>().collection('docs');
    final doc = await col.findOne(
      {'_id': req.param('id')},
      allowOperators: false,
    );
    if (doc == null) {
      return SkeinResponse.json({'error': 'not found'}, statusCode: 404);
    }
    return SkeinResponse.json(doc);
  });

  // 5. Vector search (`skein_vector`)
  app.router.post('/vectors/search', (req) async {
    final body = await req.readJson() as Map<String, Object?>;
    final rawVec = (body['vector'] as List).cast<num>();
    final vec = rawVec.map((n) => n.toDouble()).toList();
    final topK = (body['topK'] as num?)?.toInt() ?? 2;
    final hits = await req.container.get<VectorStore>().search(vec, topK: topK);
    return SkeinResponse.json({
      'hits': [
        for (final h in hits)
          {'id': h.id, 'score': h.score, 'metric': h.metric.name},
      ],
    });
  });

  // 6. Cache (`skein_cache`)
  var computeCount = 0;
  app.router.get('/cache/stats', (req) async {
    final value = await req.container.get<CacheStore>().getOrSet(
      'expensive',
      () async {
        computeCount++;
        return {'computed': computeCount};
      },
      ttl: const Duration(minutes: 5),
    );
    return SkeinResponse.json(value);
  });

  // 7. Idempotency (`skein_idempotency`)
  var orderSeq = 0;
  app.router.post('/orders', (req) async {
    final body = await req.readJson() as Map<String, Object?>;
    orderSeq++;
    return SkeinResponse.json(
      {'orderId': orderSeq, 'amount': body['amount']},
      statusCode: 201,
    );
  });

  // 8. Real LocalDiskStorage (`skein_storage`)
  app.router.post('/files/:name', (req) async {
    final bytes = await req.readBytes(maxBytes: 1024 * 1024);
    final info = await req.container.get<ObjectStorage>().put(
          req.param('name')!,
          Uint8List.fromList(bytes),
          contentType: req.raw.headers.value(HttpHeaders.contentTypeHeader) ??
              'application/octet-stream',
        );
    return SkeinResponse.json(
      {'key': info.key, 'sizeBytes': info.sizeBytes},
      statusCode: 201,
    );
  });
  app.router.get('/files/:name', (req) async {
    final obj =
        await req.container.get<ObjectStorage>().get(req.param('name')!);
    if (obj == null) {
      return SkeinResponse.json({'error': 'not found'}, statusCode: 404);
    }
    return SkeinResponse.bytes(
      obj.bytes,
      contentType: 'application/octet-stream',
    );
  });

  // 9. Background Jobs + Mail (`skein_jobs` + `skein_mail`)
  app.router.post('/jobs/welcome', (req) async {
    final body = await req.readJson() as Map<String, Object?>;
    final to = body['to'] as String;
    final id = await req.container.get<JobRunner>().enqueue(
      'send_welcome',
      {'to': to},
    );
    return SkeinResponse.json({'jobId': id}, statusCode: 202);
  });

  // 10. Webhook verification (`skein_webhook`)
  app.router.post('/webhooks/incoming', (req) async {
    final body = await req.readBytes();
    final sig = req.raw.headers.value('x-signature') ?? '';
    final ok = WebhookSigner.verifyHeader(
      body,
      headerValue: sig,
      secret: webhookSecret,
    );
    if (!ok) {
      return SkeinResponse.json({'verified': false}, statusCode: 401);
    }
    return SkeinResponse.json({'verified': true});
  });

  // 11. SSE (`skein_sse`)
  app.router.get('/events', (req) async {
    return sseResponse(
      Stream<SseEvent>.fromIterable([
        SseEvent(event: 'greeting', data: 'hello-sse', id: '1'),
      ]),
      cancellationToken: req.cancellationToken,
    );
  });

  // 12. WebSocket (`skein_ws`)
  app.router.get(
    '/ws',
    wsModule.upgrade((conn) async {
      conn.onMessage((msg) {
        conn.sendText('echo:$msg');
      });
    }),
  );

  return app;
}
