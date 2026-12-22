import 'dart:io';

import 'builder.dart';
import 'dev_runner.dart';
import 'route_generator.dart';
import 'route_scanner.dart';
import 'scaffolder.dart';

/// Current version of `skein_cli`.
const String skeinCliVersion = '0.0.1-dev.1';

/// Zero-dependency command-line interface for Skein projects.
class SkeinCli {
  /// Creates a [SkeinCli] writing output to [out] and errors to [err].
  SkeinCli({
    required this.out,
    required this.err,
    this.scanner = const RouteScanner(),
    this.generator = const RouteGenerator(),
    this.scaffolder = const SkeinScaffolder(),
  });

  /// Standard output sink.
  final StringSink out;

  /// Standard error sink.
  final StringSink err;

  /// Route scanner instance.
  final RouteScanner scanner;

  /// Route generator instance.
  final RouteGenerator generator;

  /// Project/route scaffolder instance.
  final SkeinScaffolder scaffolder;

  /// Executes the CLI with [args] and returns a process exit code.
  Future<int> run(List<String> args) async {
    if (args.isEmpty || args.contains('-h') || args.contains('--help')) {
      out.writeln(_usage);
      return 0;
    }
    if (args.length == 1 && (args.first == '-v' || args.first == '--version')) {
      out.writeln('skein $skeinCliVersion');
      return 0;
    }

    final command = args.first;
    final rest = args.sublist(1);

    try {
      switch (command) {
        case 'create':
          return _runCreate(rest);
        case 'list':
          return _runList(rest);
        case 'generate':
          return _runGenerate(rest);
        case 'new':
          return _runNew(rest);
        case 'dev':
          return await _runDev(rest);
        case 'build':
          return await _runBuild(rest);
        default:
          err.writeln('Unknown command: "$command".\n');
          err.writeln(_usage);
          return 64;
      }
    } on RouteScanException catch (e) {
      err.writeln(e.message);
      return 1;
    } on ScaffoldException catch (e) {
      err.writeln('Error: ${e.message}');
      return 1;
    } on _UsageException catch (e) {
      err.writeln('Error: ${e.message}\n');
      err.writeln(_usage);
      return 64;
    }
  }

  int _runCreate(List<String> args) {
    final parsed = _parseArgs(args, valueOptions: {'--dir', '--skein-path'});
    if (parsed.positionals.length != 1) {
      throw const _UsageException(
        'Usage: skein create <project_name> [--dir <path>] [--skein-path <path>]',
      );
    }
    final name = parsed.positionals.first;
    final parentDir =
        Directory(parsed.options['--dir'] ?? Directory.current.path);
    final dir = scaffolder.createProject(
      projectName: name,
      parentDir: parentDir,
      skeinPath: parsed.options['--skein-path'],
    );
    out
      ..writeln('Created Skein project at ${dir.path}')
      ..writeln('Next steps:')
      ..writeln('  cd ${dir.path}')
      ..writeln('  dart pub get')
      ..writeln('  skein dev');
    return 0;
  }

  int _runList(List<String> args) {
    final parsed = _parseArgs(args, valueOptions: {'--dir'});
    final projectDir =
        Directory(parsed.options['--dir'] ?? Directory.current.path);
    final manifest = scanner.scan(projectDir);
    out
      ..writeln('Routes (${manifest.registrations.length}):')
      ..writeln(manifest.formatTable());
    return 0;
  }

  int _runGenerate(List<String> args) {
    final parsed = _parseArgs(
      args,
      valueOptions: {'--dir', '--output'},
      flagOptions: {'--check'},
    );
    final projectDir =
        Directory(parsed.options['--dir'] ?? Directory.current.path);
    final outputRel =
        parsed.options['--output'] ?? RouteGenerator.defaultOutputPath;
    final checkOnly = parsed.flags.contains('--check');

    final result = generator.generate(
      projectDir,
      outputRelativePath: outputRel,
      checkOnly: checkOnly,
    );

    if (checkOnly) {
      if (result.changed) {
        err.writeln(
          '$outputRel is out of date. Run `skein generate` to update it.',
        );
        return 1;
      }
      out.writeln(
        '$outputRel is up to date '
        '(${result.manifest.registrations.length} routes).',
      );
      return 0;
    }

    out
      ..writeln(
        'Generated $outputRel '
        '(${result.manifest.registrations.length} routes):',
      )
      ..writeln(result.manifest.formatTable());
    return 0;
  }

  int _runNew(List<String> args) {
    final parsed = _parseArgs(args, valueOptions: {'--dir', '--methods'});
    if (parsed.positionals.isEmpty) {
      throw const _UsageException(
        'Usage: skein new <route|middleware> [path] [--dir <path>] [--methods get,post]',
      );
    }
    final kind = parsed.positionals.first;
    final projectDir =
        Directory(parsed.options['--dir'] ?? Directory.current.path);

    switch (kind) {
      case 'route':
        if (parsed.positionals.length < 2) {
          throw const _UsageException('Usage: skein new route <path>');
        }
        final methodsRaw = parsed.options['--methods'] ?? 'get';
        final methods = methodsRaw.split(',').where((s) => s.trim().isNotEmpty);
        final file = scaffolder.createRoute(
          projectDir: projectDir,
          routeSubpath: parsed.positionals[1],
          methods: methods.toList(growable: false),
        );
        out.writeln('Created route: ${file.path}');
        return 0;
      case 'middleware':
        final subpath =
            parsed.positionals.length >= 2 ? parsed.positionals[1] : '';
        final file = scaffolder.createMiddleware(
          projectDir: projectDir,
          routeSubpath: subpath,
        );
        out.writeln('Created middleware: ${file.path}');
        return 0;
      default:
        throw _UsageException(
          'Unknown generator "$kind". Expected "route" or "middleware".',
        );
    }
  }

  Future<int> _runDev(List<String> args) async {
    final parsed = _parseArgs(
      args,
      valueOptions: {'--dir', '--port', '--output'},
      flagOptions: {'--no-watch'},
    );
    final projectDir =
        Directory(parsed.options['--dir'] ?? Directory.current.path);
    final portStr = parsed.options['--port'];
    final port = portStr == null ? 8080 : int.tryParse(portStr);
    if (port == null || port <= 0 || port > 65535) {
      throw _UsageException('Invalid port: "$portStr".');
    }
    final outputRel =
        parsed.options['--output'] ?? RouteGenerator.defaultOutputPath;

    final runner = DevRunner(generator: generator, out: out, err: err);
    return await runner.run(
      projectDir: projectDir,
      port: port,
      watch: !parsed.flags.contains('--no-watch'),
      outputRelativePath: outputRel,
    );
  }

  Future<int> _runBuild(List<String> args) async {
    final parsed = _parseArgs(
      args,
      valueOptions: {'--dir', '--output', '--routes-output'},
      flagOptions: {'--compile'},
    );
    final projectDir =
        Directory(parsed.options['--dir'] ?? Directory.current.path);
    final outputDir = Directory(
      parsed.options['--output'] ?? '${projectDir.path}/build',
    );
    final routesOutput =
        parsed.options['--routes-output'] ?? RouteGenerator.defaultOutputPath;

    final builder = SkeinBuilder(generator: generator, out: out, err: err);
    return await builder.build(
      projectDir: projectDir,
      outputDir: outputDir,
      compile: parsed.flags.contains('--compile'),
      outputRelativePath: routesOutput,
    );
  }
}

class _UsageException implements Exception {
  const _UsageException(this.message);
  final String message;
}

class _ParsedArgs {
  const _ParsedArgs({
    required this.positionals,
    required this.options,
    required this.flags,
  });

  final List<String> positionals;
  final Map<String, String> options;
  final Set<String> flags;
}

_ParsedArgs _parseArgs(
  List<String> args, {
  Set<String> valueOptions = const {},
  Set<String> flagOptions = const {},
}) {
  final positionals = <String>[];
  final options = <String, String>{};
  final flags = <String>{};

  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (flagOptions.contains(arg)) {
      flags.add(arg);
      continue;
    }
    if (valueOptions.contains(arg)) {
      if (i + 1 >= args.length) {
        throw _UsageException('Missing value for option "$arg".');
      }
      options[arg] = args[++i];
      continue;
    }
    if (arg.startsWith('--')) {
      final eq = arg.indexOf('=');
      if (eq != -1) {
        final key = arg.substring(0, eq);
        final value = arg.substring(eq + 1);
        if (valueOptions.contains(key)) {
          options[key] = value;
          continue;
        }
      }
      throw _UsageException('Unknown option: "$arg".');
    }
    positionals.add(arg);
  }

  return _ParsedArgs(
    positionals: positionals,
    options: options,
    flags: flags,
  );
}

const String _usage = '''
Skein CLI — file-based routing & project tooling for Skein backends.

Usage: skein <command> [arguments]

Commands:
  create <name>      Scaffold a new Skein project
  list               List all routes discovered under routes/
  generate           Generate zero-reflection bin/routes.g.dart from routes/
  new route <path>   Create a new route file under routes/
  new middleware     Create a new _middleware.dart file under routes/
  dev                Start dev server with route regeneration and file watch
  build              Prepare production build (use --compile for AOT binary)

Global options:
  -h, --help         Show this help message
  -v, --version      Show CLI version
''';
