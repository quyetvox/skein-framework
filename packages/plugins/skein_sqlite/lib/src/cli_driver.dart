import 'dart:convert';
import 'dart:io';

import 'package:skein/skein.dart';

import 'config.dart';
import 'driver.dart';
import 'query.dart';

/// Real on-disk [SqliteDriver] adapter backed by the system `sqlite3` CLI
/// binary (`-json` mode, SQL passed via `stdin`).
///
/// Requires `sqlite3` to be available on `PATH` (preinstalled on macOS and
/// most Linux distributions). All positional `?` parameters are strictly
/// type-checked and escaped outside SQL string literals.
class Sqlite3CliDriver implements SqliteDriver {
  /// Creates a [Sqlite3CliDriver].
  const Sqlite3CliDriver({this.executable = 'sqlite3'});

  /// Path or name of the `sqlite3` executable.
  final String executable;

  @override
  Future<SqliteConnection> open(SqliteConfig config) async {
    final file = File(config.path);
    await file.parent.create(recursive: true);
    final conn = _Sqlite3CliConnection(executable, config);
    final initSql = StringBuffer();
    initSql.writeln('PRAGMA busy_timeout = ${config.busyTimeoutMs};');
    if (config.enableWal) {
      initSql.writeln('PRAGMA journal_mode = WAL;');
    }
    await conn._runRaw(initSql.toString(), expectJson: false);
    return conn;
  }
}

class _Sqlite3CliConnection implements SqliteConnection {
  _Sqlite3CliConnection(this._executable, this._config);

  final String _executable;
  final SqliteConfig _config;
  bool _closed = false;

  @override
  Future<SqliteResult> execute(
    SqliteQuery query, {
    CancellationToken? cancellationToken,
  }) async {
    if (_closed) {
      throw StateError('SQLite connection is closed.');
    }
    cancellationToken?.throwIfCancelled();

    final rendered = _bindParameters(query.sql, query.parameters);
    final upper = rendered.trimLeft().toUpperCase();
    final isSelect = upper.startsWith('SELECT') ||
        upper.startsWith('PRAGMA') ||
        upper.startsWith('WITH') ||
        upper.contains(' RETURNING ');

    if (isSelect) {
      final stdout = await _runRaw('$rendered;', expectJson: true);
      final rows = _parseJsonRows(stdout);
      return SqliteResult(rows: rows);
    }

    final script =
        '$rendered;\nSELECT changes() AS affected_rows, last_insert_rowid() AS last_insert_id;\n';
    final stdout = await _runRaw(script, expectJson: true);
    final rows = _parseJsonRows(stdout);
    if (rows.isEmpty) {
      return const SqliteResult();
    }
    final meta = rows.last;
    return SqliteResult(
      affectedRows: (meta['affected_rows'] as num?)?.toInt() ?? 0,
      lastInsertId: (meta['last_insert_id'] as num?)?.toInt() ?? 0,
    );
  }

  @override
  Future<List<SqliteResult>> transaction(
    List<SqliteQuery> queries, {
    CancellationToken? cancellationToken,
  }) async {
    if (_closed) {
      throw StateError('SQLite connection is closed.');
    }
    cancellationToken?.throwIfCancelled();
    final script = StringBuffer()
      ..writeln('PRAGMA busy_timeout = ${_config.busyTimeoutMs};')
      ..writeln('BEGIN IMMEDIATE;');
    for (final q in queries) {
      script
        ..write(_bindParameters(q.sql, q.parameters))
        ..writeln(';');
    }
    script.writeln('COMMIT;');
    await _runRaw(script.toString(), expectJson: false);
    return List.filled(queries.length, const SqliteResult());
  }

  @override
  Future<void> close() async {
    _closed = true;
  }

  Future<String> _runRaw(String sql, {required bool expectJson}) async {
    final args = <String>[
      '-cmd',
      '.timeout ${_config.busyTimeoutMs}',
      if (expectJson) '-json',
      _config.path,
    ];
    final process = await Process.start(_executable, args);
    process.stdin.write(sql);
    await process.stdin.close();

    final stdoutFuture = process.stdout.transform(utf8.decoder).join();
    final stderrFuture = process.stderr.transform(utf8.decoder).join();
    final exitCode = await process.exitCode;
    final stdout = await stdoutFuture;
    final stderr = await stderrFuture;

    if (exitCode != 0) {
      throw StateError('sqlite3 exited with $exitCode: ${stderr.trim()}');
    }
    return stdout;
  }

  List<Map<String, Object?>> _parseJsonRows(String output) {
    final trimmed = output.trim();
    if (trimmed.isEmpty) return const [];
    final decoded = jsonDecode(trimmed);
    if (decoded is! List) return const [];
    return decoded
        .whereType<Map<Object?, Object?>>()
        .map((row) => row.map((k, v) => MapEntry(k.toString(), v)))
        .toList();
  }
}

/// Safely binds positional `?` placeholders outside quoted SQL literals.
String _bindParameters(String sql, List<Object?> parameters) {
  final out = StringBuffer();
  var paramIndex = 0;
  var inSingle = false;
  var inDouble = false;

  for (var i = 0; i < sql.length; i++) {
    final ch = sql[i];
    if (ch == "'" && !inDouble) {
      out.write(ch);
      if (inSingle && i + 1 < sql.length && sql[i + 1] == "'") {
        out.write("'");
        i++;
      } else {
        inSingle = !inSingle;
      }
      continue;
    }
    if (ch == '"' && !inSingle) {
      out.write(ch);
      inDouble = !inDouble;
      continue;
    }
    if (ch == '?' && !inSingle && !inDouble) {
      if (paramIndex >= parameters.length) {
        throw ArgumentError(
          'Missing SQLite parameter for placeholder #$paramIndex.',
        );
      }
      out.write(_toSqlLiteral(parameters[paramIndex++]));
      continue;
    }
    out.write(ch);
  }

  if (paramIndex != parameters.length) {
    throw ArgumentError(
      'Too many SQLite parameters: expected $paramIndex, got ${parameters.length}.',
    );
  }
  return out.toString();
}

String _toSqlLiteral(Object? value) {
  if (value == null) return 'NULL';
  if (value is bool) return value ? '1' : '0';
  if (value is int) return '$value';
  if (value is double) {
    if (!value.isFinite) {
      throw ArgumentError.value(value, 'parameter', 'Float must be finite.');
    }
    return '$value';
  }
  if (value is String) {
    if (value.contains('\u0000')) {
      throw ArgumentError(
          'SQLite string parameter must not contain NUL bytes.');
    }
    return "'${value.replaceAll("'", "''")}'";
  }
  if (value is List<int>) {
    final hex =
        value.map((b) => (b & 0xff).toRadixString(16).padLeft(2, '0')).join();
    return "X'$hex'";
  }
  throw ArgumentError.value(
    value,
    'parameter',
    'Unsupported SQLite parameter type: ${value.runtimeType}.',
  );
}
