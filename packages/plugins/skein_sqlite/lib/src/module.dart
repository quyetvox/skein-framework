import 'package:skein/skein.dart';

import 'cli_driver.dart';
import 'config.dart';
import 'database.dart';
import 'driver.dart';

/// Skein module that registers a [SqliteDatabase] singleton, wires a readiness
/// probe, and closes the database on shutdown.
class SkeinSqliteModule extends SkeinModule {
  /// Creates a [SkeinSqliteModule]. Uses [Sqlite3CliDriver] when [driver] is
  /// omitted.
  SkeinSqliteModule({
    required this.config,
    SqliteDriver? driver,
    this.healthCheckName = 'sqlite',
  }) : _driver = driver ?? const Sqlite3CliDriver();

  /// SQLite configuration.
  final SqliteConfig config;

  /// Readiness probe name.
  final String healthCheckName;

  final SqliteDriver _driver;
  SqliteDatabase? _db;

  @override
  String get name => 'skein_sqlite';

  @override
  void register(Container container) {
    final db = SqliteDatabase(config: config, driver: _driver);
    _db = db;
    container.registerSingleton<SqliteDatabase>(db);
  }

  @override
  void boot(SkeinApp app) {
    final db = _db;
    if (db != null) {
      app.health.registerReadinessCheck(healthCheckName, db.ping);
    }
  }

  @override
  Future<void> dispose() async {
    final db = _db;
    _db = null;
    await db?.close();
  }
}
