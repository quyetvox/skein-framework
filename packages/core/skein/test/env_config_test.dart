import 'dart:io';

import 'package:skein/skein.dart';
import 'package:test/test.dart';

void main() {
  group('EnvConfig.parseDotEnv', () {
    test('parses comments, export, quotes, escapes, and inline comments', () {
      const content = '''
\uFEFF# Database settings
HOST=0.0.0.0 # bind all interfaces
export PORT=8080
SINGLE='literal # value'
DOUBLE="line1\\nline2\\t\\"ok\\""
EMPTY=
URL=https://example.com/path#fragment
INVALID-KEY=ignored
''';
      final parsed = EnvConfig.parseDotEnv(content);
      expect(parsed, {
        'HOST': '0.0.0.0',
        'PORT': '8080',
        'SINGLE': 'literal # value',
        'DOUBLE': 'line1\nline2\t"ok"',
        'EMPTY': '',
        'URL': 'https://example.com/path#fragment',
      });
    });

    test('fromDotEnv does not override existing environment by default', () {
      final dir = Directory.systemTemp.createTempSync('skein_env_test_');
      addTearDown(() => dir.deleteSync(recursive: true));

      final envFile = File('${dir.path}/.env')
        ..writeAsStringSync('PORT=3000\nAPP_NAME=demo\n');

      final config = EnvConfig.fromDotEnv(
        path: envFile.path,
        environment: {'PORT': '9090'},
      );
      expect(config.optionalInt('PORT', defaultValue: 8080), 9090);
      expect(config.optionalString('APP_NAME'), 'demo');

      final overriding = EnvConfig.fromDotEnv(
        path: envFile.path,
        environment: {'PORT': '9090'},
        override: true,
      );
      expect(overriding.optionalInt('PORT', defaultValue: 8080), 3000);
    });

    test('fromDotEnv ignores missing file cleanly', () {
      final config = EnvConfig.fromDotEnv(
        path: '/nonexistent/skein-missing.env',
        environment: {'PORT': '8081'},
      );
      expect(config.optionalInt('PORT', defaultValue: 8080), 8081);
    });
  });

  group('EnvConfig validation', () {
    test('collects multiple errors and throws ConfigValidationException', () {
      final env = EnvConfig({
        'PORT': 'not-an-int',
        'DEBUG': 'maybe',
      });
      env.requireString('DATABASE_URL');
      env.optionalInt('PORT', defaultValue: 8080, min: 1, max: 65535);
      env.optionalBool('DEBUG');

      expect(
        env.throwIfInvalid,
        throwsA(
          isA<ConfigValidationException>().having(
            (e) => e.errors.length,
            'error count',
            3,
          ),
        ),
      );
    });
  });
}
