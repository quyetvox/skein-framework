import 'dart:math';

import 'package:skein_query_builder/skein_query_builder.dart';
import 'package:test/test.dart';

void main() {
  group('Multi-dialect SELECT compilation', () {
    test('postgres uses double quotes and @pN named placeholders', () {
      final built = QueryBuilder.select('users', dialect: SqlDialect.postgres)
          .columns(['id', 'email'])
          .selectAs('users.full_name', 'name')
          .whereEq('status', 'active')
          .whereLike('email', '%@example.com')
          .orderBy('created_at', ascending: false)
          .limit(20, offset: 40)
          .build();

      expect(
        built.sql,
        'SELECT "id", "email", "users"."full_name" AS "name" '
        'FROM "users" '
        'WHERE "status" = @p0 AND "email" LIKE @p1 '
        'ORDER BY "created_at" DESC LIMIT 20 OFFSET 40',
      );
      expect(built.params, {'p0': 'active', 'p1': '%@example.com'});
      expect(built.positionalParams, ['active', '%@example.com']);
    });

    test('mysql uses backticks and ? positional placeholders', () {
      final built = QueryBuilder.select('users', dialect: SqlDialect.mysql)
          .columns(['id', 'email'])
          .whereEq('status', 'active')
          .whereBetween('age', 18, 65)
          .paginate(2, 10)
          .build();

      expect(
        built.sql,
        'SELECT `id`, `email` FROM `users` '
        'WHERE `status` = ? AND `age` BETWEEN ? AND ? '
        'LIMIT 10 OFFSET 10',
      );
      expect(built.positionalParams, ['active', 18, 65]);
      expect(built.params, {'p0': 'active', 'p1': 18, 'p2': 65});
    });

    test('sqlite uses double quotes and ? positional placeholders', () {
      final built = QueryBuilder.select('items', dialect: SqlDialect.sqlite)
          .whereEq('enabled', 1)
          .limit(5)
          .build();

      expect(built.sql, 'SELECT * FROM "items" WHERE "enabled" = ? LIMIT 5');
      expect(built.positionalParams, [1]);
    });
  });

  group('Regression fixes from hui_backend query_builder_v2 audit', () {
    test('whereEq(col, null) emits IS NULL instead of binding column name', () {
      final built = QueryBuilder.select('users')
          .whereEq('deleted_at', null)
          .whereNotEq('verified_at', null)
          .build();

      expect(
        built.sql,
        'SELECT * FROM "users" '
        'WHERE "deleted_at" IS NULL AND "verified_at" IS NOT NULL',
      );
      expect(built.params, isEmpty);
      expect(built.positionalParams, isEmpty);
    });

    test('whereIn empty list emits 1 = 0 (never drops filter)', () {
      final built = QueryBuilder.select('users')
          .whereEq('tenant_id', 7)
          .whereIn('id', []).build();

      expect(
        built.sql,
        'SELECT * FROM "users" WHERE "tenant_id" = @p0 AND 1 = 0',
      );
      expect(built.params, {'p0': 7});
    });

    test('whereNotIn empty list emits 1 = 1', () {
      final built = QueryBuilder.select('users').whereNotIn('id', []).build();
      expect(built.sql, 'SELECT * FROM "users" WHERE 1 = 1');
    });

    test('FROM subquery and JOIN subquery merge params without collisions', () {
      final fromSub = QueryBuilder.select('orders')
          .columns(['id', 'user_id', 'amount']).where('amount', '>=', 100);
      final joinSub = QueryBuilder.select('refunds')
          .columns(['order_id']).whereEq('reason', 'fraud');

      final built = QueryBuilder.fromSubquery(fromSub, alias: 'o')
          .columns(['o.id', 'o.amount'])
          .joinSubquery(
            joinSub,
            alias: 'r',
            leftColumn: 'o.id',
            rightColumn: 'r.order_id',
            type: JoinType.inner,
          )
          .whereEq('o.user_id', 42)
          .build();

      expect(
        built.sql,
        'SELECT "o"."id", "o"."amount" '
        'FROM (SELECT "id", "user_id", "amount" FROM "orders" WHERE "amount" >= @p0) AS "o" '
        'INNER JOIN (SELECT "order_id" FROM "refunds" WHERE "reason" = @p1) AS "r" '
        'ON "o"."id" = "r"."order_id" '
        'WHERE "o"."user_id" = @p2',
      );
      expect(built.params, {'p0': 100, 'p1': 'fraud', 'p2': 42});
      expect(built.positionalParams, [100, 'fraud', 42]);
    });

    test('build() is deterministic (no static global counter)', () {
      final q = QueryBuilder.select('users').whereEq('email', 'a@b.com');
      final first = q.build();
      final second = q.build();
      expect(first.sql, second.sql);
      expect(first.params, second.params);
    });

    test('immutability: branching base query does not mutate original', () {
      final base = QueryBuilder.select('users').whereEq('active', true);
      final admins = base.whereEq('role', 'admin').limit(5);
      final countSql = base.buildCount();

      expect(
        base.build().sql,
        'SELECT * FROM "users" WHERE "active" = @p0',
      );
      expect(
        admins.build().sql,
        'SELECT * FROM "users" WHERE "active" = @p0 AND "role" = @p1 LIMIT 5',
      );
      expect(
        countSql.sql,
        'SELECT COUNT(*) AS "total" FROM "users" WHERE "active" = @p0',
      );
    });

    test('buildCount() wraps subquery when GROUP BY is present', () {
      final built = QueryBuilder.select('orders')
          .columns(['user_id'])
          .whereEq('status', 'paid')
          .groupBy(['user_id'])
          .limit(10)
          .buildCount();

      expect(
        built.sql,
        'SELECT COUNT(*) AS "total" '
        'FROM (SELECT "user_id" FROM "orders" WHERE "status" = @p0 GROUP BY "user_id") AS "_count_sub"',
      );
      expect(built.params, {'p0': 'paid'});
    });

    test('BuiltSql.toString() never leaks raw parameter values', () {
      const secret = 'super-secret-password-value';
      final built =
          QueryBuilder.select('users').whereEq('password_hash', secret).build();

      expect(built.toString(), isNot(contains(secret)));
      expect(built.toString(), contains('params: 1'));
    });

    test('PaginatedResult validates bounds and avoids division by zero', () {
      expect(
        () => PaginatedResult(data: const [], total: 10, page: 0, perPage: 10),
        throwsArgumentError,
      );
      expect(
        () => PaginatedResult(data: const [], total: 10, page: 1, perPage: 0),
        throwsArgumentError,
      );
      expect(
        () => PaginatedResult(data: const [], total: -1, page: 1, perPage: 10),
        throwsArgumentError,
      );

      final empty = PaginatedResult<int>(
        data: const [],
        total: 0,
        page: 1,
        perPage: 20,
      );
      expect(empty.lastPage, 0);
      expect(empty.hasNextPage, isFalse);
      expect(empty.hasPreviousPage, isFalse);

      final p = PaginatedResult<int>(
        data: const [1, 2],
        total: 25,
        page: 2,
        perPage: 10,
      );
      expect(p.lastPage, 3);
      expect(p.hasNextPage, isTrue);
      expect(p.hasPreviousPage, isTrue);
    });
  });

  group('SQL injection protection & input validation', () {
    test('rejects unsafe identifiers and operators', () {
      expect(
        () => QueryBuilder.select('users; DROP TABLE users'),
        throwsArgumentError,
      );
      expect(
        () => QueryBuilder.select('users').whereEq('id = 1 OR 1=1', 1),
        throwsArgumentError,
      );
      expect(
        () => QueryBuilder.select('users').orderBy('id; --'),
        throwsArgumentError,
      );
      expect(
        () => QueryBuilder.select('users').where('id', 'IS OR', 1),
        throwsArgumentError,
      );
      expect(
        () => QueryBuilder.select('users', alias: 'u; --'),
        throwsArgumentError,
      );
    });

    test('whereRaw rejects extra params without matching ? placeholders', () {
      final q =
          QueryBuilder.select('users').whereRaw('active = true', params: [1]);
      expect(q.build, throwsArgumentError);
    });
  });

  group('Write operations & nested groups', () {
    test('nested whereGroup and orWhereGroup', () {
      final built = QueryBuilder.select('users')
          .whereEq('tenant_id', 1)
          .orWhereGroup((q) {
        q.whereEq('role', 'owner');
        q.group((inner) {
          inner.whereEq('role', 'editor');
          inner.whereEq('verified', true);
        });
      }).build();

      expect(
        built.sql,
        'SELECT * FROM "users" '
        'WHERE "tenant_id" = @p0 AND ("role" = @p1 OR ("role" = @p2 AND "verified" = @p3))',
      );
      expect(built.positionalParams, [1, 'owner', 'editor', true]);
    });

    test('INSERT and INSERT_MANY compile cleanly and validate row keys', () {
      final insert = QueryBuilder.insert(
        'users',
        {'email': 'a@b.com', 'name': 'Alice'},
        dialect: SqlDialect.mysql,
      ).build();
      expect(
        insert.sql,
        'INSERT INTO `users` (`email`, `name`) VALUES (?, ?)',
      );
      expect(insert.positionalParams, ['a@b.com', 'Alice']);

      final many = QueryBuilder.insertMany(
        'users',
        [
          {'email': 'a@b.com', 'name': 'Alice'},
          {'email': 'c@d.com', 'name': 'Bob'},
        ],
        dialect: SqlDialect.postgres,
      ).build();
      expect(
        many.sql,
        'INSERT INTO "users" ("email", "name") VALUES (@p0, @p1), (@p2, @p3)',
      );
      expect(many.params, {
        'p0': 'a@b.com',
        'p1': 'Alice',
        'p2': 'c@d.com',
        'p3': 'Bob',
      });

      expect(
        () => QueryBuilder.insertMany('users', [
          {'email': 'a@b.com', 'name': 'Alice'},
          {'email': 'c@d.com'},
        ]),
        throwsArgumentError,
      );
    });

    test('UPDATE with rawExpressions and DELETE', () {
      final upd = QueryBuilder.update(
        'posts',
        {'title': 'Updated'},
        rawExpressions: {'views': '"views" + 1'},
        dialect: SqlDialect.postgres,
      ).whereEq('id', 9).build();

      expect(
        upd.sql,
        'UPDATE "posts" SET "title" = @p0, "views" = "views" + 1 WHERE "id" = @p1',
      );
      expect(upd.params, {'p0': 'Updated', 'p1': 9});

      final del = QueryBuilder.delete('sessions', dialect: SqlDialect.mysql)
          .where('expires_at', '<', '2026-01-01')
          .build();
      expect(del.sql, 'DELETE FROM `sessions` WHERE `expires_at` < ?');
      expect(del.positionalParams, ['2026-01-01']);
    });
  });

  group('Property-based invariants across dialects', () {
    test(
        'placeholder count always matches bound parameters and never inlines values',
        () {
      final rng = Random(42);
      const ops = ['=', '!=', '<', '<=', '>', '>=', 'LIKE'];

      for (final dialect in SqlDialect.values) {
        for (var i = 0; i < 60; i++) {
          var q = QueryBuilder.select('records', dialect: dialect);
          final expectedValues = <Object?>[];

          final clauseCount = 1 + rng.nextInt(5);
          for (var c = 0; c < clauseCount; c++) {
            final col = 'col_$c';
            final mode = rng.nextInt(4);
            if (mode == 0) {
              final val = 'val_${i}_${c}_sentinel';
              q = q.where(col, ops[rng.nextInt(ops.length)], val);
              expectedValues.add(val);
            } else if (mode == 1) {
              q = q.whereEq(col, null);
            } else if (mode == 2) {
              final listLen = rng.nextInt(4);
              final values = List.generate(listLen, (j) => 'in_${i}_${c}_$j');
              q = q.whereIn(col, values);
              expectedValues.addAll(values);
            } else {
              final lo = rng.nextInt(50);
              final hi = lo + rng.nextInt(50);
              q = q.whereBetween(col, lo, hi);
              expectedValues
                ..add(lo)
                ..add(hi);
            }
          }

          final built = q.build();
          expect(built.params.length, expectedValues.length);
          expect(built.positionalParams, expectedValues);
          expect(built.toString(), isNot(contains('sentinel')));

          if (dialect == SqlDialect.postgres) {
            final matches = RegExp(r'@p\d+').allMatches(built.sql).length;
            expect(matches, expectedValues.length);
          } else {
            final matches = RegExp(r'\?').allMatches(built.sql).length;
            expect(matches, expectedValues.length);
          }
        }
      }
    });
  });
}
