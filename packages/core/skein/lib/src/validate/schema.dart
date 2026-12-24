/// A single structured validation failure.
///
/// Never embeds raw input values so sensitive fields (passwords, tokens) cannot
/// leak into logs or HTTP responses.
final class FieldIssue {
  /// Creates a [FieldIssue].
  const FieldIssue({
    required this.path,
    required this.code,
    required this.message,
  });

  /// Dot/bracket path to the invalid field (for example `'user.email'` or `'items[2]'`).
  final String path;

  /// Stable machine-readable error code (for example `'required'`, `'too_long'`).
  final String code;

  /// Short human-readable diagnostic message without echoing raw input.
  final String message;

  /// Serializes this issue to a JSON-encodable map.
  Map<String, Object?> toJson() => <String, Object?>{
        'path': path,
        'code': code,
        'message': message,
      };

  @override
  String toString() =>
      path.isEmpty ? '$code: $message' : '$path ($code): $message';
}

/// Exception thrown by [Schema.parseOrThrow] when validation fails.
final class SchemaValidationException implements Exception {
  /// Creates a [SchemaValidationException] from a non-empty list of [issues].
  SchemaValidationException(List<FieldIssue> issues)
      : issues = List.unmodifiable(issues);

  /// All structured validation failures collected during parsing.
  final List<FieldIssue> issues;

  /// Serializes all issues to a JSON-encodable list.
  List<Map<String, Object?>> toJson() =>
      issues.map((e) => e.toJson()).toList(growable: false);

  @override
  String toString() =>
      'SchemaValidationException(${issues.map((e) => e.toString()).join('; ')})';
}

/// Non-throwing result returned by [Schema.validate].
final class ValidationResult<T> {
  ValidationResult._({this.value, required List<FieldIssue> issues})
      : issues = List.unmodifiable(issues);

  /// Creates a successful result carrying [value].
  factory ValidationResult.ok(T value) =>
      ValidationResult._(value: value, issues: const []);

  /// Creates a failed result carrying [issues].
  factory ValidationResult.err(List<FieldIssue> issues) =>
      ValidationResult._(issues: issues);

  /// Validated output value (only meaningful when [isValid] is `true`).
  final T? value;

  /// Validation issues (empty when [isValid] is `true`).
  final List<FieldIssue> issues;

  /// Whether validation succeeded with zero issues.
  bool get isValid => issues.isEmpty;

  /// Returns [value] or throws [SchemaValidationException] if invalid.
  T getOrThrow() {
    if (!isValid) {
      throw SchemaValidationException(issues);
    }
    return value as T;
  }
}

/// How [ObjectSchema] handles keys not declared in its field map.
enum UnknownKeyPolicy {
  /// Reject unknown keys with `unknown_field` (secure default).
  reject,

  /// Silently drop unknown keys from the validated output map.
  strip,

  /// Preserve unknown keys in the validated output map.
  allow,
}

/// Base contract for all schemas.
abstract class Schema<T> {
  const Schema._();

  /// Creates a string schema.
  static StringSchema string() => const StringSchema();

  /// Creates an integer schema (`int` only, rejects `double` and strings).
  static IntSchema integer() => const IntSchema();

  /// Creates a finite number schema (`int` or `double`, rejects `NaN`/`Infinity`).
  static NumberSchema number() => const NumberSchema();

  /// Creates a boolean schema (`bool` only).
  static BoolSchema boolean() => const BoolSchema();

  /// Creates an array schema validating each element against [itemSchema].
  static ArraySchema<E> array<E>(
    Schema<E> itemSchema, {
    int? minLength,
    int? maxLength = 1000,
  }) =>
      ArraySchema<E>(itemSchema, minLength: minLength, maxLength: maxLength);

  /// Creates an object schema validating a `Map` against [fields].
  ///
  /// Defaults to [UnknownKeyPolicy.reject] to prevent mass assignment.
  static ObjectSchema object(
    Map<String, Schema<Object?>> fields, {
    UnknownKeyPolicy unknownKeys = UnknownKeyPolicy.reject,
  }) =>
      ObjectSchema(fields, unknownKeys: unknownKeys);

  /// Marks this schema as optional (accepts missing keys and `null`).
  Schema<T?> optional() => _OptionalSchema<T>(this);

  /// Validates [input] and returns a [ValidationResult] without throwing.
  ValidationResult<T> validate(
    Object? input, {
    int maxDepth = 16,
  }) {
    final issues = <FieldIssue>[];
    final out = _parse(input, '', 0, maxDepth, issues);
    if (issues.isNotEmpty) {
      return ValidationResult<T>.err(issues);
    }
    return ValidationResult<T>.ok(out as T);
  }

  /// Validates [input] and returns the parsed value or throws [SchemaValidationException].
  T parseOrThrow(
    Object? input, {
    int maxDepth = 16,
  }) =>
      validate(input, maxDepth: maxDepth).getOrThrow();

  Object? _parse(
    Object? input,
    String path,
    int depth,
    int maxDepth,
    List<FieldIssue> issues,
  );

  bool get _isOptional => false;

  static bool _checkDepth(
    String path,
    int depth,
    int maxDepth,
    List<FieldIssue> issues,
  ) {
    if (depth > maxDepth) {
      issues.add(
        FieldIssue(
          path: path,
          code: 'max_depth_exceeded',
          message: 'Input exceeds maximum nesting depth of $maxDepth.',
        ),
      );
      return false;
    }
    return true;
  }
}

final class _OptionalSchema<T> extends Schema<T?> {
  const _OptionalSchema(this._inner) : super._();

  final Schema<T> _inner;

  @override
  bool get _isOptional => true;

  @override
  Object? _parse(
    Object? input,
    String path,
    int depth,
    int maxDepth,
    List<FieldIssue> issues,
  ) {
    if (input == null) {
      return null;
    }
    return _inner._parse(input, path, depth, maxDepth, issues);
  }
}

/// Schema validating strings with optional trimming, length bounds, and format.
final class StringSchema extends Schema<String> {
  /// Creates a [StringSchema].
  const StringSchema({
    bool trim = false,
    int? minLength,
    int? maxLength,
    bool isEmail = false,
  })  : _trim = trim,
        _minLength = minLength,
        _maxLength = maxLength,
        _isEmail = isEmail,
        super._();

  static final RegExp _emailPattern = RegExp(
    r'^[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}$',
  );

  final bool _trim;
  final int? _minLength;
  final int? _maxLength;
  final bool _isEmail;

  /// Trims leading and trailing whitespace before length/format checks.
  StringSchema trim() => StringSchema(
        trim: true,
        minLength: _minLength,
        maxLength: _maxLength,
        isEmail: _isEmail,
      );

  /// Requires at least [length] characters.
  StringSchema min(int length) => StringSchema(
        trim: _trim,
        minLength: length,
        maxLength: _maxLength,
        isEmail: _isEmail,
      );

  /// Allows at most [length] characters.
  StringSchema max(int length) => StringSchema(
        trim: _trim,
        minLength: _minLength,
        maxLength: length,
        isEmail: _isEmail,
      );

  /// Requires a basic valid email address shape (bounded to prevent ReDoS).
  StringSchema email() => StringSchema(
        trim: _trim,
        minLength: _minLength,
        maxLength: _maxLength ?? 254,
        isEmail: true,
      );

  @override
  Object? _parse(
    Object? input,
    String path,
    int depth,
    int maxDepth,
    List<FieldIssue> issues,
  ) {
    if (input is! String) {
      issues.add(
        FieldIssue(
          path: path,
          code: 'invalid_type',
          message: 'Expected a string.',
        ),
      );
      return null;
    }
    final value = _trim ? input.trim() : input;
    final minLen = _minLength;
    if (minLen != null && value.length < minLen) {
      issues.add(
        FieldIssue(
          path: path,
          code: 'too_short',
          message: 'Must be at least $minLen characters.',
        ),
      );
    }
    final maxLen = _maxLength;
    if (maxLen != null && value.length > maxLen) {
      issues.add(
        FieldIssue(
          path: path,
          code: 'too_long',
          message: 'Must be at most $maxLen characters.',
        ),
      );
      return value;
    }
    if (_isEmail && !_emailPattern.hasMatch(value)) {
      issues.add(
        FieldIssue(
          path: path,
          code: 'invalid_email',
          message: 'Must be a valid email address.',
        ),
      );
    }
    return value;
  }
}

/// Schema validating exact integers with optional inclusive bounds.
final class IntSchema extends Schema<int> {
  /// Creates an [IntSchema].
  const IntSchema({int? min, int? max})
      : _min = min,
        _max = max,
        super._();

  final int? _min;
  final int? _max;

  /// Inclusive minimum value.
  IntSchema min(int value) => IntSchema(min: value, max: _max);

  /// Inclusive maximum value.
  IntSchema max(int value) => IntSchema(min: _min, max: value);

  @override
  Object? _parse(
    Object? input,
    String path,
    int depth,
    int maxDepth,
    List<FieldIssue> issues,
  ) {
    if (input is! int) {
      issues.add(
        FieldIssue(
          path: path,
          code: 'invalid_type',
          message: 'Expected an integer.',
        ),
      );
      return null;
    }
    final minVal = _min;
    if (minVal != null && input < minVal) {
      issues.add(
        FieldIssue(
          path: path,
          code: 'too_small',
          message: 'Must be >= $minVal.',
        ),
      );
    }
    final maxVal = _max;
    if (maxVal != null && input > maxVal) {
      issues.add(
        FieldIssue(
          path: path,
          code: 'too_large',
          message: 'Must be <= $maxVal.',
        ),
      );
    }
    return input;
  }
}

/// Schema validating finite numbers (`int` or `double`).
final class NumberSchema extends Schema<num> {
  /// Creates a [NumberSchema].
  const NumberSchema({num? min, num? max})
      : _min = min,
        _max = max,
        super._();

  final num? _min;
  final num? _max;

  /// Inclusive minimum value.
  NumberSchema min(num value) => NumberSchema(min: value, max: _max);

  /// Inclusive maximum value.
  NumberSchema max(num value) => NumberSchema(min: _min, max: value);

  @override
  Object? _parse(
    Object? input,
    String path,
    int depth,
    int maxDepth,
    List<FieldIssue> issues,
  ) {
    if (input is! num || !input.isFinite) {
      issues.add(
        FieldIssue(
          path: path,
          code: 'invalid_type',
          message: 'Expected a finite number.',
        ),
      );
      return null;
    }
    final minVal = _min;
    if (minVal != null && input < minVal) {
      issues.add(
        FieldIssue(
          path: path,
          code: 'too_small',
          message: 'Must be >= $minVal.',
        ),
      );
    }
    final maxVal = _max;
    if (maxVal != null && input > maxVal) {
      issues.add(
        FieldIssue(
          path: path,
          code: 'too_large',
          message: 'Must be <= $maxVal.',
        ),
      );
    }
    return input;
  }
}

/// Schema validating booleans.
final class BoolSchema extends Schema<bool> {
  /// Creates a [BoolSchema].
  const BoolSchema() : super._();

  @override
  Object? _parse(
    Object? input,
    String path,
    int depth,
    int maxDepth,
    List<FieldIssue> issues,
  ) {
    if (input is! bool) {
      issues.add(
        FieldIssue(
          path: path,
          code: 'invalid_type',
          message: 'Expected a boolean.',
        ),
      );
      return null;
    }
    return input;
  }
}

/// Schema validating a list of items with bounded length.
final class ArraySchema<E> extends Schema<List<E>> {
  /// Creates an [ArraySchema].
  const ArraySchema(
    this._itemSchema, {
    int? minLength,
    int? maxLength = 1000,
  })  : _minLength = minLength,
        _maxLength = maxLength,
        super._();

  final Schema<E> _itemSchema;
  final int? _minLength;
  final int? _maxLength;

  @override
  Object? _parse(
    Object? input,
    String path,
    int depth,
    int maxDepth,
    List<FieldIssue> issues,
  ) {
    if (!Schema._checkDepth(path, depth, maxDepth, issues)) {
      return null;
    }
    if (input is! List) {
      issues.add(
        FieldIssue(
          path: path,
          code: 'invalid_type',
          message: 'Expected an array.',
        ),
      );
      return null;
    }
    final minLen = _minLength;
    if (minLen != null && input.length < minLen) {
      issues.add(
        FieldIssue(
          path: path,
          code: 'too_short',
          message: 'Must contain at least $minLen items.',
        ),
      );
    }
    final maxLen = _maxLength;
    if (maxLen != null && input.length > maxLen) {
      issues.add(
        FieldIssue(
          path: path,
          code: 'too_long',
          message: 'Must contain at most $maxLen items.',
        ),
      );
      return null;
    }
    final result = <E>[];
    for (var i = 0; i < input.length; i++) {
      final itemPath = '$path[$i]';
      final before = issues.length;
      final parsed =
          _itemSchema._parse(input[i], itemPath, depth + 1, maxDepth, issues);
      if (issues.length == before) {
        result.add(parsed as E);
      }
    }
    return result;
  }
}

/// Schema validating a JSON-like object map against declared [fields].
final class ObjectSchema extends Schema<Map<String, Object?>> {
  /// Creates an [ObjectSchema].
  ObjectSchema(
    Map<String, Schema<Object?>> fields, {
    this.unknownKeys = UnknownKeyPolicy.reject,
  })  : _fields = Map.unmodifiable(fields),
        super._();

  final Map<String, Schema<Object?>> _fields;

  /// Policy for keys not present in [_fields].
  final UnknownKeyPolicy unknownKeys;

  @override
  Object? _parse(
    Object? input,
    String path,
    int depth,
    int maxDepth,
    List<FieldIssue> issues,
  ) {
    if (!Schema._checkDepth(path, depth, maxDepth, issues)) {
      return null;
    }
    if (input is! Map) {
      issues.add(
        FieldIssue(
          path: path,
          code: 'invalid_type',
          message: 'Expected an object.',
        ),
      );
      return null;
    }

    final result = <String, Object?>{};
    for (final entry in _fields.entries) {
      final key = entry.key;
      final schema = entry.value;
      final childPath = path.isEmpty ? key : '$path.$key';
      if (!input.containsKey(key)) {
        if (!schema._isOptional) {
          issues.add(
            FieldIssue(
              path: childPath,
              code: 'required',
              message: 'Field is required.',
            ),
          );
        }
        continue;
      }
      final before = issues.length;
      final parsed =
          schema._parse(input[key], childPath, depth + 1, maxDepth, issues);
      if (issues.length == before) {
        result[key] = parsed;
      }
    }

    if (unknownKeys != UnknownKeyPolicy.strip) {
      for (final key in input.keys) {
        final keyStr = key.toString();
        if (!_fields.containsKey(keyStr)) {
          if (unknownKeys == UnknownKeyPolicy.reject) {
            final childPath = path.isEmpty ? keyStr : '$path.$keyStr';
            issues.add(
              FieldIssue(
                path: childPath,
                code: 'unknown_field',
                message: 'Unexpected field.',
              ),
            );
          } else {
            result[keyStr] = input[key];
          }
        }
      }
    }

    return result;
  }
}
