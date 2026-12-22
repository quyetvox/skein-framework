import 'package:skein/skein.dart';

/// Example module exposing a simple greeting endpoint.
class GreetingModule extends SkeinModule {
  @override
  String get name => 'greeting';

  @override
  void boot(SkeinApp app) {
    app.router.get('/hello/:name', (req) {
      final name = req.param('name') ?? 'world';
      return SkeinResponse.json({'message': 'Hello, $name!'});
    });
  }
}

Future<void> main() async {
  final app = SkeinApp()..use(GreetingModule());
  final server = await app.start(port: 8080);
  print('Skein server running at http://${server.address.host}:${server.port}');
}
