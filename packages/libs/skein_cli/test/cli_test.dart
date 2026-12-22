import 'dart:io';

import 'package:skein_cli/skein_cli.dart';
import 'package:test/test.dart';

void main() {
  late Directory tempDir;
  late StringBuffer out;
  late StringBuffer err;
  late SkeinCli cli;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('skein_cli_e2e_');
    out = StringBuffer();
    err = StringBuffer();
    cli = SkeinCli(out: out, err: err);
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('supports --help and --version', () async {
    expect(await cli.run(['--help']), 0);
    expect(out.toString(), contains('Skein CLI'));

    out.clear();
    expect(await cli.run(['--version']), 0);
    expect(out.toString().trim(), 'skein $skeinCliVersion');
  });

  test('returns exit code 64 on unknown command or invalid port', () async {
    expect(await cli.run(['nope']), 64);
    expect(err.toString(), contains('Unknown command'));

    err.clear();
    expect(await cli.run(['dev', '--port', '99999']), 64);
    expect(err.toString(), contains('Invalid port'));
  });

  test('full workflow: create -> new -> list -> generate --check -> build',
      () async {
    final createCode = await cli.run([
      'create',
      'orders_api',
      '--dir',
      tempDir.path,
    ]);
    expect(createCode, 0);

    final projectPath = '${tempDir.path}/orders_api';

    expect(
      await cli.run([
        'new',
        'route',
        'orders/[id]',
        '--dir',
        projectPath,
        '--methods',
        'get,delete',
      ]),
      0,
    );
    expect(
      await cli.run([
        'new',
        'middleware',
        'orders',
        '--dir',
        projectPath,
      ]),
      0,
    );

    // Before regenerating, --check must detect staleness.
    err.clear();
    expect(
      await cli.run(['generate', '--check', '--dir', projectPath]),
      1,
    );
    expect(err.toString(), contains('out of date'));

    // Regenerate and verify --check now passes.
    expect(await cli.run(['generate', '--dir', projectPath]), 0);
    expect(await cli.run(['generate', '--check', '--dir', projectPath]), 0);

    // List includes all 3 endpoints with middleware depth.
    out.clear();
    expect(await cli.run(['list', '--dir', projectPath]), 0);
    expect(out.toString(), contains('GET'));
    expect(out.toString(), contains('/orders/:id'));
    expect(out.toString(), contains('[mw: 2]'));

    // Build without --compile succeeds and keeps Dockerfile.
    expect(await cli.run(['build', '--dir', projectPath]), 0);
    expect(File('$projectPath/Dockerfile').existsSync(), isTrue);
  });
}
