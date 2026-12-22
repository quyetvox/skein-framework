import 'dart:io';

import 'package:skein/skein.dart';

class Task {
  Task({required this.id, required this.title, this.done = false});

  final String id;
  String title;
  bool done;

  Map<String, Object?> toJson() => {'id': id, 'title': title, 'done': done};
}

SkeinApp buildApp() {
  final tasks = <String, Task>{};
  var nextId = 1;

  final app = SkeinApp(
    config: SkeinConfig(
      instanceName: 'in-memory-crud',
      cors: CorsConfig(allowedOrigins: const ['http://localhost:3000']),
    ),
    logger: JsonConsoleLogger(),
  );

  app.router.group('/tasks', (group) {
    group.get('/', (_) {
      return SkeinResponse.json({
        'items': tasks.values.map((t) => t.toJson()).toList(),
      });
    });

    group.post('/', (req) async {
      final body = await req.readJson();
      if (body is! Map<String, Object?>) {
        throw const BadRequestException('Expected JSON object.');
      }
      final title = (body['title'] as String?)?.trim() ?? '';
      if (title.isEmpty) {
        throw ValidationException({
          'title': ['must not be empty'],
        });
      }
      final id = '${nextId++}';
      final task = Task(id: id, title: title);
      tasks[id] = task;
      return SkeinResponse.json(task.toJson(), statusCode: HttpStatus.created);
    });

    group.get('/:id', (req) {
      final task = tasks[req.param('id')];
      if (task == null) {
        throw const NotFoundException('Task not found.');
      }
      return SkeinResponse.json(task.toJson());
    });

    group.delete('/:id', (req) {
      final removed = tasks.remove(req.param('id'));
      if (removed == null) {
        throw const NotFoundException('Task not found.');
      }
      return SkeinResponse.noContent();
    });
  });

  return app;
}

Future<void> main() async {
  final app = buildApp();
  final server = await app.start(port: 8080);
  stdout.writeln(
    'in_memory_crud listening on http://${server.address.host}:${server.port}',
  );
}
