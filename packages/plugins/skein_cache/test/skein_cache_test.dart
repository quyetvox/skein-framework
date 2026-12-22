import 'dart:async';

import 'package:skein/skein.dart';
import 'package:skein_cache/skein_cache.dart';
import 'package:skein_testing/skein_testing.dart';
import 'package:test/test.dart';

void main() {
  test('enforces TTL expiration and LRU eviction at maxEntries', () async {
    var now = DateTime.utc(2026, 1, 1);
    final cache = InMemoryCacheStore(
      maxEntries: 2,
      defaultTtl: const Duration(seconds: 10),
      clock: () => now,
    );
    addTearDown(cache.close);

    await cache.set('a', 1);
    await cache.set('b', 2);
    // Touch 'a' so 'b' becomes least-recently-used.
    expect(await cache.get('a'), 1);

    await cache.set('c', 3);
    expect(await cache.get('b'), isNull);
    expect(await cache.get('a'), 1);
    expect(await cache.get('c'), 3);

    now = now.add(const Duration(seconds: 10));
    expect(await cache.get('a'), isNull);
    expect(await cache.get('c'), isNull);
  });

  test('getOrSet coalesces concurrent misses (singleflight) and skips errors',
      () async {
    final cache = InMemoryCacheStore();
    addTearDown(cache.close);

    var loads = 0;
    final gate = Completer<String>();
    Future<String> load() {
      loads++;
      return gate.future;
    }

    final f1 = cache.getOrSet('k', load);
    final f2 = cache.getOrSet('k', load);
    await Future<void>.delayed(Duration.zero);
    gate.complete('value');

    expect(await Future.wait([f1, f2]), ['value', 'value']);
    expect(loads, 1);
    expect(await cache.get('k'), 'value');

    // Failed loader must not poison the cache.
    await expectLater(
      cache.getOrSet<String>('err', () async => throw StateError('boom')),
      throwsStateError,
    );
    expect(await cache.get('err'), isNull);
  });

  test('SkeinCacheModule isolates two SkeinApp instances', () async {
    final app1 = SkeinApp(config: const SkeinConfig(instanceName: 'c1'))
      ..use(SkeinCacheModule());
    app1.router.get('/v', (req) async {
      final v = await req.container.get<CacheStore>().getOrSet(
            'who',
            () async => 'one',
          );
      return SkeinResponse.json({'v': v});
    });

    final app2 = SkeinApp(config: const SkeinConfig(instanceName: 'c2'))
      ..use(SkeinCacheModule());
    app2.router.get('/v', (req) async {
      final v = await req.container.get<CacheStore>().getOrSet(
            'who',
            () async => 'two',
          );
      return SkeinResponse.json({'v': v});
    });

    final c1 = await SkeinTestClient.start(app1);
    final c2 = await SkeinTestClient.start(app2);
    try {
      expect((await c1.get('/v')).jsonMap()['v'], 'one');
      expect((await c2.get('/v')).jsonMap()['v'], 'two');
    } finally {
      await c1.close();
      await c2.close();
    }
  });
}
