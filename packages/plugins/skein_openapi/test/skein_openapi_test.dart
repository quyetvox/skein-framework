import 'package:skein/skein.dart';
import 'package:skein_openapi/skein_openapi.dart';
import 'package:skein_testing/skein_testing.dart';
import 'package:test/test.dart';

void main() {
  test('serves OpenAPI 3.1 JSON and escapes HTML in docs page', () async {
    final doc = OpenApiDocument(
      title: 'Demo <API>',
      version: '1.0.0',
      enableBearerAuth: true,
    )
      ..get('/items', summary: 'List items', tags: ['items'])
      ..post(
        '/items',
        summary: 'Create <script>alert(1)</script>',
        requiresAuth: true,
        requestBodySchema: {
          'type': 'object',
          'properties': {
            'name': {'type': 'string'},
          },
          'required': ['name'],
        },
        responses: {201: 'Created'},
      );

    final app = SkeinApp()..use(SkeinOpenApiModule(document: doc));
    final client = await SkeinTestClient.start(app);
    try {
      final spec = await client.get('/openapi.json');
      expect(spec.statusCode, 200);
      final json = spec.jsonMap();
      expect(json['openapi'], '3.1.0');
      expect((json['paths'] as Map).containsKey('/items'), isTrue);
      expect(json['components'], isNotNull);

      final docs = await client.get('/docs');
      expect(docs.statusCode, 200);
      expect(docs.header('content-type'), contains('text/html'));
      expect(docs.body, isNot(contains('<script>alert(1)</script>')));
      expect(docs.body, contains('&lt;script&gt;'));
    } finally {
      await client.close();
    }
  });
}
