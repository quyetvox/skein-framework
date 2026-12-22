import 'dart:io';

import 'package:skein_cli/skein_cli.dart';

Future<void> main(List<String> args) async {
  final cli = SkeinCli(out: stdout, err: stderr);
  exitCode = await cli.run(args);
}
