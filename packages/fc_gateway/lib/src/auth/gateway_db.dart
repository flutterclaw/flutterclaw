import 'dart:io';

import 'package:logging/logging.dart';
import 'package:sqlite3/sqlite3.dart';

final Logger _log = Logger('fc.gateway.store');

/// The one connection to `gateway.db`, which knows who may connect.
///
/// Secrets never reach it, only their hashes.
final class GatewayDb {
  GatewayDb._(this._db) {
    _db
      ..execute('PRAGMA journal_mode = WAL')
      // It is seldom written, and whoever was removed must not be back after the
      // phone has lost its power.
      ..execute('PRAGMA synchronous = FULL')
      ..execute('PRAGMA foreign_keys = ON')
      ..execute('PRAGMA busy_timeout = 2000')
      ..execute('PRAGMA journal_size_limit = 1048576')
      ..execute('PRAGMA cache_size = -512');
    _migrate();
  }

  factory GatewayDb.memory() => GatewayDb._(sqlite3.openInMemory());

  /// Opens the database, creating it if needed. A damaged file is set aside and
  /// a new one is started: every client then has to sign in again.
  factory GatewayDb.open(String path) {
    File(path).parent.createSync(recursive: true);
    try {
      return GatewayDb._(sqlite3.open(path));
    } on SqliteException catch (error, stack) {
      // SQLITE_CORRUPT and SQLITE_NOTADB.
      if (error.resultCode != 11 && error.resultCode != 26) rethrow;
      final aside =
          '$path.damaged-${DateTime.now().toUtc().millisecondsSinceEpoch}';
      _log.severe('gateway.db is damaged, moved to $aside', error, stack);
      for (final suffix in const ['', '-wal', '-shm']) {
        final file = File('$path$suffix');
        if (file.existsSync()) file.renameSync('$aside$suffix');
      }
      return GatewayDb._(sqlite3.open(path));
    }
  }

  static const List<String> _migrations = [
    '''
    CREATE TABLE clients(
      id TEXT PRIMARY KEY,
      kind TEXT NOT NULL,
      label TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      last_used_at INTEGER,
      address TEXT,
      app TEXT,
      can_approve INTEGER NOT NULL,
      can_administer INTEGER NOT NULL,
      device_id TEXT UNIQUE,
      device TEXT
    ) STRICT, WITHOUT ROWID;

    CREATE TABLE tokens(
      hash BLOB PRIMARY KEY,
      client_id TEXT NOT NULL REFERENCES clients(id) ON DELETE CASCADE,
      purpose TEXT NOT NULL,
      -- Tokens issued together, and those they were exchanged for.
      grant_id TEXT NOT NULL,
      parent_grant TEXT,
      created_at INTEGER NOT NULL,
      expires_at INTEGER,
      -- When something issued in exchange for this one was first used.
      retired_at INTEGER
    ) STRICT, WITHOUT ROWID;
    CREATE INDEX tokens_by_client ON tokens(client_id, grant_id);

    CREATE TABLE facts(
      name TEXT PRIMARY KEY,
      value TEXT NOT NULL
    ) STRICT, WITHOUT ROWID;
    ''',
  ];

  final Database _db;
  bool _closed = false;

  void _migrate() {
    final current = _db.select('PRAGMA user_version').first.columnAt(0) as int;
    if (current > _migrations.length) {
      throw StateError('gateway.db was written by a newer FlutterClaw');
    }
    for (var version = current; version < _migrations.length; version++) {
      transaction(() {
        _db
          ..execute(_migrations[version])
          ..execute('PRAGMA user_version = ${version + 1}');
      });
    }
  }

  ResultSet select(String sql, [List<Object?> args = const []]) =>
      _db.select(sql, args);

  Row? selectOne(String sql, [List<Object?> args = const []]) =>
      _db.select(sql, args).firstOrNull;

  int run(String sql, [List<Object?> args = const []]) {
    _db.execute(sql, args);
    return _db.updatedRows;
  }

  T transaction<T>(T Function() body) {
    _db.execute('BEGIN IMMEDIATE');
    try {
      final result = body();
      _db.execute('COMMIT');
      return result;
    } catch (_) {
      if (!_db.autocommit) _db.execute('ROLLBACK');
      rethrow;
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _db.close();
  }
}
