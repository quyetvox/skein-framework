import 'dart:async';
import 'dart:io';

import 'route_generator.dart';
import 'route_scanner.dart';

/// Runs a Skein development server with automatic route generation and
/// debounced process restarts on file changes.
class DevRunner {
  /// Creates a [DevRunner].
  DevRunner({
    this.generator = const RouteGenerator(),
    required this.out,
    required this.err,
  });

  /// Generator invoked before starting and after every change.
  final RouteGenerator generator;

  /// Output stream sink.
  final StringSink out;

  /// Error stream sink.
  final StringSink err;

  /// Starts the dev server in [projectDir].
  ///
  /// Returns the exit code once terminated by SIGINT/SIGTERM or (when
  /// [watch] is `false`) when the child process exits.
  Future<int> run({
    required Directory projectDir,
    int port = 8080,
    bool watch = true,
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

    Process? child;
    var shuttingDown = false;
    Timer? debounce;
    final watchers = <StreamSubscription<FileSystemEvent>>[];

    Future<void> stopChild() async {
      final proc = child;
      if (proc == null) {
        return;
      }
      child = null;
      proc.kill(ProcessSignal.sigterm);
      try {
        await proc.exitCode.timeout(const Duration(seconds: 3));
      } on TimeoutException {
        proc.kill(ProcessSignal.sigkill);
      }
    }

    Future<Process> startChild() async {
      final proc = await Process.start(
        Platform.resolvedExecutable,
        const ['run', 'bin/server.dart'],
        workingDirectory: projectDir.path,
        environment: {
          ...Platform.environment,
          'PORT': '$port',
        },
        mode: ProcessStartMode.inheritStdio,
      );
      return proc;
    }

    Future<void> restart() async {
      if (shuttingDown) {
        return;
      }
      try {
        final result = generator.generate(
          projectDir,
          outputRelativePath: outputRelativePath,
        );
        if (result.changed) {
          out.writeln(
            '[skein] Regenerated $outputRelativePath '
            '(${result.manifest.registrations.length} routes).',
          );
        }
      } on RouteScanException catch (e) {
        err.writeln('[skein] ${e.message}');
        return;
      }

      out.writeln('[skein] Restarting server...');
      await stopChild();
      child = await startChild();
    }

    child = await startChild();

    if (!watch) {
      return await child!.exitCode;
    }

    final generatedAbs = File(
      '${projectDir.path}/$outputRelativePath',
    ).absolute.path.replaceAll('\\', '/');

    for (final dirName in const ['routes', 'lib', 'bin']) {
      final dir = Directory('${projectDir.path}/$dirName');
      if (!dir.existsSync()) {
        continue;
      }
      final sub = dir.watch(recursive: true).listen((event) {
        final path = event.path.replaceAll('\\', '/');
        if (!path.endsWith('.dart')) {
          return;
        }
        if (path == generatedAbs) {
          return;
        }
        debounce?.cancel();
        debounce = Timer(const Duration(milliseconds: 200), restart);
      });
      watchers.add(sub);
    }

    final done = Completer<int>();
    StreamSubscription<ProcessSignal>? sigintSub;
    StreamSubscription<ProcessSignal>? sigtermSub;

    Future<void> shutdown() async {
      if (shuttingDown) {
        return;
      }
      shuttingDown = true;
      debounce?.cancel();
      for (final sub in watchers) {
        await sub.cancel();
      }
      await sigintSub?.cancel();
      await sigtermSub?.cancel();
      await stopChild();
      if (!done.isCompleted) {
        done.complete(0);
      }
    }

    sigintSub = ProcessSignal.sigint.watch().listen((_) => shutdown());
    if (!Platform.isWindows) {
      sigtermSub = ProcessSignal.sigterm.watch().listen((_) => shutdown());
    }

    return await done.future;
  }
}
