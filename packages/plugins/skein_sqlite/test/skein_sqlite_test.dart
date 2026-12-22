import 'dart:io';

import 'package:skein/skein.dart';
import 'package:skein_sqlite/skein_sqlite.dart';
import 'package:skein_testing/skein_testing.dart';
import 'package:test/test.dart';

void main() {
  test('Sqlite3CliDriver executes real CRUD, QueryBuilder, and transactions',
      () async {
    final dir = await Directory.systemTemp.createTemp('skein_sqlite_test_');
    addTearDown(() => dir.delete(recursive: true));

    final db = SqliteDatabase(
      config: SqliteConfig(path: '${dir.path}/app.db'),
      driver: const Sqlite3CliDriver(),
    );
    addTearDown(db.close);

    await db.execute(const SqliteQuery(
      'CREATE TABLE items (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, note TEXT)',
    ));

    // Parameter with quotes & SQL-injection-like string must be safely escaped.
    final inserted = await db.executeBuilt(
      QueryBuilder.insert(
        'items',
        {
          'name': "O'Reilly",
          'note': "'; DROP TABLE items; --",
        },
        dialect: SqlDialect.sqlite,
      ).build(),
    );
    expect(inserted.affectedRows, 1);
    expect(inserted.lastInsertId, 1);

    final selected = await db.executeBuilt(
      QueryBuilder.select('items', dialect: SqlDialect.sqlite)
          .columns(['id', 'name', 'note'])
          .where('name', '=', "O'Reilly")
          .build(),
    );
    expect(selected.rows.length, 1);
    expect(selected.rows.single['note'], "'; DROP TABLE items; --");

    // Wrong dialect must be rejected.
    final pgBuilt = QueryBuilder.select('items', dialect: SqlDialect.postgres)
        .where('id', '=', 1)
        .build();
    expect(() => SqliteQuery.fromBuilt(pgBuilt), throwsArgumentError);

    // Atomic transaction inserts two rows.
    await db.transaction([
      const SqliteQuery(
        'INSERT INTO items (name, note) VALUES (?, ?)',
        parameters: ['tx1', 'ok'],
      ),
      const SqliteQuery(
        'INSERT INTO items (name, note) VALUES (?, ?)',
        parameters: ['tx2', 'ok'],
      ),
    ]);

    final all = await db.execute(
      const SqliteQuery('SELECT COUNT(*) AS cnt FROM items'),
    );
    expect(all.rows.single['cnt'], 3);
  });

  test('SkeinSqliteModule registers readiness probe and closes cleanly',
      () async {
    final dir = await Directory.systemTemp.createTemp('skein_sqlite_mod_');
    addTearDown(() => dir.delete(recursive: true));

    final app = SkeinApp()
      ..enableHealthEndpoints()
      ..use(
        SkeinSqliteModule(
          config: SqliteConfig(path: '${dir.path}/mod.db'),
        ),
      );
    final client = await SkeinTestClient.start(app);
    try {
      final ready = await client.get('/readyz');
      expect(ready.statusCode, 200);
      expect(ready.body, contains('sqlite'));
    } finally {
      await client.close();
    }
  });
}
