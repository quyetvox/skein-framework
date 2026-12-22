import 'package:skein_validate/skein_validate.dart';
import 'package:test/test.dart';

void main() {
  group('skein_validate', () {
    final userSchema = Schema.object({
      'email': Schema.string().trim().email().max(254),
      'name': Schema.string().trim().min(1).max(100),
      'age': Schema.integer().min(0).max(150).optional(),
      'score': Schema.number().min(0).max(100).optional(),
      'active': Schema.boolean().optional(),
      'tags': Schema.array(
        Schema.string().min(1).max(20),
        maxLength: 5,
      ).optional(),
    });

    test('parses valid object and trims strings', () {
      final result = userSchema.validate({
        'email': '  alice@example.com  ',
        'name': '  Alice  ',
        'age': 30,
        'score': 98.5,
        'active': true,
        'tags': ['dart', 'backend'],
      });

      expect(result.isValid, isTrue);
      expect(result.issues, isEmpty);
      expect(result.value, {
        'email': 'alice@example.com',
        'name': 'Alice',
        'age': 30,
        'score': 98.5,
        'active': true,
        'tags': ['dart', 'backend'],
      });
    });

    test('rejects unknown keys by default (anti mass-assignment)', () {
      final result = userSchema.validate({
        'email': 'alice@example.com',
        'name': 'Alice',
        'isAdmin': true,
      });

      expect(result.isValid, isFalse);
      expect(result.issues.single.path, 'isAdmin');
      expect(result.issues.single.code, 'unknown_field');
    });

    test('strip and allow unknown key policies behave explicitly', () {
      final stripSchema = Schema.object(
        {'name': Schema.string()},
        unknownKeys: UnknownKeyPolicy.strip,
      );
      expect(
        stripSchema.parseOrThrow({'name': 'Bob', 'extra': 123}),
        {'name': 'Bob'},
      );

      final allowSchema = Schema.object(
        {'name': Schema.string()},
        unknownKeys: UnknownKeyPolicy.allow,
      );
      expect(
        allowSchema.parseOrThrow({'name': 'Bob', 'extra': 123}),
        {'name': 'Bob', 'extra': 123},
      );
    });

    test('never echoes raw secret input in error messages', () {
      const secret = 'SuperSecretPassword!123';
      final passwordSchema = Schema.object({
        'password': Schema.string().email(),
      });
      final result = passwordSchema.validate({'password': secret});
      expect(result.isValid, isFalse);
      expect(result.issues.single.toString(), isNot(contains(secret)));
    });

    test('rejects non-finite numbers (NaN, Infinity)', () {
      final numSchema = Schema.number();
      expect(numSchema.validate(double.nan).issues.single.code, 'invalid_type');
      expect(
        numSchema.validate(double.infinity).issues.single.code,
        'invalid_type',
      );
      expect(
        numSchema.validate(double.negativeInfinity).issues.single.code,
        'invalid_type',
      );
    });

    test('enforces maxDepth against deeply nested payloads', () {
      final nested = Schema.object({
        'a': Schema.object({
          'b': Schema.object({'c': Schema.string()}),
        }),
      });
      final payload = {
        'a': {
          'b': {'c': 'ok'},
        },
      };

      expect(nested.validate(payload, maxDepth: 4).isValid, isTrue);
      final failed = nested.validate(payload, maxDepth: 1);
      expect(failed.isValid, isFalse);
      expect(failed.issues.any((i) => i.code == 'max_depth_exceeded'), isTrue);
    });

    test('reports nested array element paths clearly', () {
      final res = userSchema.validate({
        'email': 'alice@example.com',
        'name': 'Alice',
        'tags': ['ok', '', 'valid'],
      });
      expect(res.isValid, isFalse);
      expect(res.issues.single.path, 'tags[1]');
      expect(res.issues.single.code, 'too_short');
    });

    test('enforces array maxLength bound', () {
      final res = userSchema.validate({
        'email': 'alice@example.com',
        'name': 'Alice',
        'tags': ['a', 'b', 'c', 'd', 'e', 'f'],
      });
      expect(res.isValid, isFalse);
      expect(res.issues.single.path, 'tags');
      expect(res.issues.single.code, 'too_long');
    });

    test('parseOrThrow throws ValidationException with JSON issues', () {
      expect(
        () => userSchema.parseOrThrow(<String, Object?>{}),
        throwsA(
          isA<ValidationException>().having(
            (e) => e.toJson().map((i) => i['path']).toSet(),
            'missing required paths',
            {'email', 'name'},
          ),
        ),
      );
    });

    test('property: integer schema rejects non-int inputs and enforces bounds',
        () {
      final schema = Schema.integer().min(-10).max(10);
      final invalidTypes = <Object?>[null, '5', 5.0, true, [], {}];
      for (final value in invalidTypes) {
        expect(schema.validate(value).isValid, isFalse);
      }
      for (var i = -20; i <= 20; i++) {
        final expectedValid = i >= -10 && i <= 10;
        expect(schema.validate(i).isValid, expectedValid, reason: 'i=$i');
      }
    });
  });
}
