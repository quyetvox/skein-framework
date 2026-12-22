import 'dart:io';

import 'route_generator.dart';
import 'route_scanner.dart';
import 'scaffolder.dart';

/// Builds a Skein project for production deployment.
class SkeinBuilder {
  /// Creates a [SkeinBuilder].
  SkeinBuilder({
    this.generator = const RouteGenerator(),
    required this.out,
    required this.err,
  });

  /// Generator used to update `bin/routes.g.dart` before building.
  final RouteGenerator generator;

  /// Output stream sink.
  final StringSink out;

  /// Error stream sink.
  final StringSink err;

  /// Generates routes, ensures a `Dockerfile` exists, and optionally compiles
  /// `bin/server.dart` to a native AOT executable under [outputDir].
  Future<int> build({
    required Directory projectDir,
    required Directory outputDir,
    bool compile = false,
    String outputRelativePath = RouteGenerator.defaultOutputPath,
  }) async {
    final serverFile = File('${projectDir.path}/bin/server.dart');
    if (!serverFile.existsSync()) {
      err.writeln('Error: bin/server.dart not found in ${projectDir.path}.');
      return 1;
    }

    try {
      final result = generator.generate(
        projectDir,
        outputRelativePath: outputRelativePath,
      );
      out.writeln(
        'Generated $outputRelativePath '
        '(${result.manifest.registrations.length} routes).',
      );
    } on RouteScanException catch (e) {
      err.writeln(e.message);
      return 1;
    }

    final dockerfile = File('${projectDir.path}/Dockerfile');
    if (!dockerfile.existsSync()) {
      dockerfile.writeAsStringSync(defaultDockerfile);
      out.writeln('Created Dockerfile.');
    }

    if (!compile) {
      out.writeln('Build preparation complete. Use --compile for AOT binary.');
      return 0;
    }

    outputDir.createSync(recursive: true);
    final binaryName = Platform.isWindows ? 'server.exe' : 'server';
    final outBinary = '${outputDir.path}/$binaryName';

    out.writeln('Compiling bin/server.dart -> $outBinary ...');
    final result = await Process.run(
      Platform.resolvedExecutable,
      ['compile', 'exe', 'bin/server.dart', '-o', outBinary],
      workingDirectory: projectDir.path,
    );

    if (result.stdout is String && (result.stdout as String).isNotEmpty) {
      out.write(result.stdout);
    }
    if (result.stderr is String && (result.stderr as String).isNotEmpty) {
      err.write(result.stderr);
    }
    if (result.exitCode != 0) {
      err.writeln('Error: AOT compilation failed (exit ${result.exitCode}).');
      return result.exitCode;
    }

    out.writeln('Built $outBinary successfully.');
    return 0;
  }
}
