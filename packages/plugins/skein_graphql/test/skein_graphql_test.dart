import 'package:skein/skein.dart';
import 'package:skein_graphql/skein_graphql.dart';
import 'package:skein_testing/skein_testing.dart';
import 'package:test/test.dart';

class _FakeExecutor implements GraphQLExecutor {
  _FakeExecutor(this.handler);

  final Future<GraphQLResult> Function(
    GraphQLRequest request,
    GraphQLContext context,
  ) handler;

  @override
  Future<GraphQLResult> execute(
    GraphQLRequest request,
    GraphQLContext context,
  ) {
    return handler(request, context);
  }
}

void main() {
  test('analyzeGraphQLQuery ignores strings/comments and detects introspection',
      () {
    final analysis = analyzeGraphQLQuery('''
      # __schema in comment should be ignored
      query GetUser(\$id: ID!) {
        user(id: \$id) {
          id
          bio # "__type" in comment
          note: text(default: "{ a { b { c } } } __schema")
        }
      }
    ''');
    expect(analysis.depth, 2);
    expect(analysis.hasIntrospection, isFalse);
    expect(analysis.fieldCount, greaterThanOrEqualTo(3));

    final intro = analyzeGraphQLQuery('{ __schema { types { name } } }');
    expect(intro.hasIntrospection, isTrue);

    expect(
      () => analyzeGraphQLQuery('{ user { id }'),
      throwsA(isA<GraphQLSyntaxException>()),
    );
  });

  test('enforces maxQueryLength, maxDepth, maxComplexity, and introspection',
      () async {
    final app = SkeinApp()
      ..use(
        SkeinGraphQLModule(
          config: GraphQLConfig(
            maxQueryLength: 80,
            maxDepth: 2,
            maxComplexity: 4,
            allowIntrospection: false,
          ),
          executor: _FakeExecutor(
            (req, ctx) async => GraphQLResult(data: {'ok': true}),
          ),
        ),
      );

    final client = await SkeinTestClient.start(app);
    try {
      // Valid query
      final ok = await client.post(
        '/graphql',
        jsonBody: {'query': '{ user { id } }'},
      );
      expect(ok.statusCode, 200);
      expect(ok.jsonMap()['data'], {'ok': true});

      // Too deep
      final deep = await client.post(
        '/graphql',
        jsonBody: {'query': '{ a { b { c } } }'},
      );
      expect(deep.statusCode, 400);
      expect(deep.body, contains('depth'));

      // Too complex
      final complex = await client.post(
        '/graphql',
        jsonBody: {'query': '{ a b c d e }'},
      );
      expect(complex.statusCode, 400);
      expect(complex.body, contains('complexity'));

      // Too long
      final longQuery = await client.post(
        '/graphql',
        jsonBody: {'query': '{ ${'a' * 90} }'},
      );
      expect(longQuery.statusCode, 400);
      expect(longQuery.body, contains('length'));

      // Introspection blocked
      final intro = await client.post(
        '/graphql',
        jsonBody: {'query': '{ __schema { queryType } }'},
      );
      expect(intro.statusCode, 403);
      expect(intro.body, contains('introspection'));
    } finally {
      await client.close();
    }
  });

  test('masks unexpected executor errors by default', () async {
    final app = SkeinApp()
      ..use(
        SkeinGraphQLModule(
          executor: _FakeExecutor(
            (_, __) async => throw StateError('secret-db-connection-string'),
          ),
        ),
      );

    final client = await SkeinTestClient.start(app);
    try {
      final res =
          await client.post('/graphql', jsonBody: {'query': '{ ping }'});
      expect(res.statusCode, 500);
      expect(res.body, isNot(contains('secret-db-connection-string')));
      expect(res.body, contains('Internal server error.'));
    } finally {
      await client.close();
    }
  });

  test('isolates two SkeinApp instances', () async {
    final app1 = SkeinApp(config: const SkeinConfig(instanceName: 'gql1'))
      ..use(
        SkeinGraphQLModule(
          executor: _FakeExecutor(
            (_, __) async => const GraphQLResult(data: {'app': 'one'}),
          ),
        ),
      );
    final app2 = SkeinApp(config: const SkeinConfig(instanceName: 'gql2'))
      ..use(
        SkeinGraphQLModule(
          executor: _FakeExecutor(
            (_, __) async => const GraphQLResult(data: {'app': 'two'}),
          ),
        ),
      );

    final c1 = await SkeinTestClient.start(app1);
    final c2 = await SkeinTestClient.start(app2);
    try {
      expect(
        (await c1.post('/graphql', jsonBody: {'query': '{ app }'}))
            .jsonMap()['data'],
        {'app': 'one'},
      );
      expect(
        (await c2.post('/graphql', jsonBody: {'query': '{ app }'}))
            .jsonMap()['data'],
        {'app': 'two'},
      );
    } finally {
      await c1.close();
      await c2.close();
    }
  });
}
