import 'package:skein/skein.dart';
import 'package:skein_testing/skein_testing.dart';
import 'package:skein_vector/skein_vector.dart';
import 'package:test/test.dart';

void main() {
  test('validates dimensions, finite floats, and topK bounds', () async {
    final store = InMemoryVectorStore(
      VectorConfig(dimensions: 3, maxTopK: 2, maxRecords: 2),
    );
    addTearDown(store.close);

    await expectLater(
      store.upsert(VectorRecord(id: 'bad-dim', vector: [1, 2])),
      throwsArgumentError,
    );
    await expectLater(
      store.upsert(VectorRecord(id: 'nan', vector: [1, double.nan, 0])),
      throwsArgumentError,
    );
    await expectLater(
      store.upsert(VectorRecord(id: 'inf', vector: [1, double.infinity, 0])),
      throwsArgumentError,
    );

    await store.upsert(VectorRecord(id: 'a', vector: [1, 0, 0]));
    await store.upsert(VectorRecord(id: 'b', vector: [0, 1, 0]));
    await expectLater(
      store.upsert(VectorRecord(id: 'c', vector: [0, 0, 1])),
      throwsStateError,
    );

    await expectLater(
      store.search([1, 0, 0], topK: 3),
      throwsArgumentError,
    );
    await expectLater(
      store.search([1, 0, 0], filter: {r'$where': 'x'}),
      throwsArgumentError,
    );
  });

  test('ranks cosine, euclidean, and dotProduct hits accurately', () async {
    final cosine = InMemoryVectorStore(
      VectorConfig(dimensions: 2, distanceMetric: DistanceMetric.cosine),
    );
    await cosine
        .upsert(VectorRecord(id: 'x', vector: [1, 0], metadata: {'tag': 'a'}));
    await cosine.upsert(
        VectorRecord(id: 'diag', vector: [1, 1], metadata: {'tag': 'b'}));
    await cosine
        .upsert(VectorRecord(id: 'y', vector: [0, 1], metadata: {'tag': 'a'}));

    final cHits = await cosine.search([1, 0], topK: 2);
    expect(cHits.map((h) => h.id), ['x', 'diag']);
    expect(cHits.first.score, closeTo(1.0, 1e-9));
    expect(cHits.first.metric, DistanceMetric.cosine);

    final filtered = await cosine.search([1, 0], filter: {'tag': 'a'});
    expect(filtered.map((h) => h.id), ['x', 'y']);
    await cosine.close();

    final l2 = InMemoryVectorStore(
      VectorConfig(dimensions: 2, distanceMetric: DistanceMetric.euclidean),
    );
    await l2.upsert(VectorRecord(id: 'near', vector: [1, 0]));
    await l2.upsert(VectorRecord(id: 'far', vector: [10, 0]));
    final l2Hits = await l2.search([0, 0]);
    expect(l2Hits.map((h) => h.id), ['near', 'far']);
    expect(l2Hits.first.score, closeTo(1.0, 1e-9));
    await l2.close();

    final dot = InMemoryVectorStore(
      VectorConfig(dimensions: 2, distanceMetric: DistanceMetric.dotProduct),
    );
    await dot.upsert(VectorRecord(id: 'small', vector: [1, 0]));
    await dot.upsert(VectorRecord(id: 'big', vector: [5, 0]));
    final dotHits = await dot.search([2, 0]);
    expect(dotHits.map((h) => h.id), ['big', 'small']);
    expect(dotHits.first.score, closeTo(10.0, 1e-9));
    await dot.close();
  });

  test('SkeinVectorModule isolates two SkeinApp instances and closes on stop',
      () async {
    final s1 = InMemoryVectorStore(VectorConfig(dimensions: 2));
    final s2 = InMemoryVectorStore(VectorConfig(dimensions: 2));
    await s1.upsert(VectorRecord(id: 'doc-1', vector: [1, 0]));
    await s2.upsert(VectorRecord(id: 'doc-2', vector: [1, 0]));

    final app1 = SkeinApp(config: const SkeinConfig(instanceName: 'app1'))
      ..use(SkeinVectorModule(store: s1));
    app1.router.get('/search', (req) async {
      final hits =
          await req.container.get<VectorStore>().search([1, 0], topK: 1);
      return SkeinResponse.json({'id': hits.first.id});
    });

    final app2 = SkeinApp(config: const SkeinConfig(instanceName: 'app2'))
      ..use(SkeinVectorModule(store: s2));
    app2.router.get('/search', (req) async {
      final hits =
          await req.container.get<VectorStore>().search([1, 0], topK: 1);
      return SkeinResponse.json({'id': hits.first.id});
    });

    final c1 = await SkeinTestClient.start(app1);
    final c2 = await SkeinTestClient.start(app2);
    try {
      expect((await c1.get('/search')).jsonMap()['id'], 'doc-1');
      expect((await c2.get('/search')).jsonMap()['id'], 'doc-2');
    } finally {
      await c1.close();
      await c2.close();
    }

    await expectLater(s1.search([1, 0]), throwsStateError);
    await expectLater(s2.search([1, 0]), throwsStateError);
  });
}
