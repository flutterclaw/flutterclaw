import 'dart:io';

import 'package:logging/logging.dart';
import 'package:sqlite3/sqlite3.dart';

final Logger _log = Logger('fc.phone.lending');

/// The one connection to `lending.db`: what the user has decided about other
/// machines, and what their agents did.
final class LendingDb {
  LendingDb._(this._db) {
    _db
      ..execute('PRAGMA journal_mode = WAL')
      // Every commit is on disk: a decision to stop lending must survive the
      // battery running out, and so must the note that a change was begun.
      ..execute('PRAGMA synchronous = FULL')
      ..execute('PRAGMA busy_timeout = 2000')
      ..execute('PRAGMA journal_size_limit = 1048576')
      ..execute('PRAGMA cache_size = -512');
    _migrate();
  }

  factory LendingDb.memory() => LendingDb._(sqlite3.openInMemory());

  /// Opens the database, creating it if needed. A damaged file is set aside and
  /// an empty one is started, so that nothing is lent.
  factory LendingDb.open(String path) {
    File(path).parent.createSync(recursive: true);
    Database? opened;
    try {
      final db = LendingDb._(opened = sqlite3.open(path));
      final check = db.selectOne('PRAGMA quick_check(1)')?.columnAt(0);
      if (check == 'ok') {
        _tables.forEach(db.select);
        return db;
      }
      _log.severe('lending.db is damaged: $check');
    } on SqliteException catch (error, stack) {
      if (!isDamage(error)) {
        opened?.close();
        rethrow;
      }
      _log.severe('lending.db is damaged', error, stack);
    } on StateError {
      opened?.close();
      rethrow;
    }
    opened?.close();
    final aside =
        '$path.damaged-${DateTime.now().toUtc().millisecondsSinceEpoch}';
    for (final suffix in const ['', '-wal', '-shm']) {
      final file = File('$path$suffix');
      if (file.existsSync()) file.renameSync('$aside$suffix');
    }
    return LendingDb._(sqlite3.open(path));
  }

  /// SQLITE_CORRUPT, SQLITE_NOTADB, and tables that are not as we made them.
  static bool isDamage(SqliteException error) =>
      const {1, 11, 26}.contains(error.resultCode);

  /// Fail when a table or a column that is needed does not exist.
  static const List<String> _tables = [
    'SELECT id, is_lent FROM machines LIMIT 0',
    'SELECT machine_id, agent_id, rules FROM rules LIMIT 0',
    'SELECT id, at, machine_id, agent_id, action, detail, from_time, to_time, '
        'chat_id, outcome, problem FROM history LIMIT 0',
    'SELECT machine_id, request_id, at, result FROM journal LIMIT 0',
    'SELECT id, machine_id, agent_id, at FROM alarms LIMIT 0',
    'SELECT machine_id, agent_id FROM agents LIMIT 0',
  ];

  static const List<String> _migrations = [
    '''
    CREATE TABLE machines(
      id TEXT PRIMARY KEY,
      is_lent INTEGER NOT NULL
    ) STRICT, WITHOUT ROWID;

    -- The rules of the machine itself have the agent ''.
    CREATE TABLE rules(
      machine_id TEXT NOT NULL,
      agent_id TEXT NOT NULL,
      rules TEXT NOT NULL,
      PRIMARY KEY(machine_id, agent_id)
    ) STRICT, WITHOUT ROWID;

    CREATE TABLE history(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      at INTEGER NOT NULL,
      machine_id TEXT NOT NULL,
      agent_id TEXT,
      action TEXT NOT NULL,
      detail TEXT,
      from_time INTEGER,
      to_time INTEGER,
      chat_id TEXT,
      outcome TEXT NOT NULL,
      problem TEXT
    ) STRICT;
    CREATE INDEX history_by_machine ON history(machine_id, id);
    CREATE INDEX history_by_time ON history(at);

    -- Changes made for requests of Hermes servers.
    CREATE TABLE journal(
      machine_id TEXT NOT NULL,
      request_id TEXT NOT NULL,
      at INTEGER NOT NULL,
      result TEXT,
      PRIMARY KEY(machine_id, request_id)
    ) STRICT, WITHOUT ROWID;
    CREATE INDEX journal_by_time ON journal(at);

    -- Whose alarm it is, because an agent sees only its own.
    CREATE TABLE alarms(
      id TEXT PRIMARY KEY,
      machine_id TEXT NOT NULL,
      agent_id TEXT,
      at INTEGER NOT NULL
    ) STRICT, WITHOUT ROWID;

    CREATE TABLE agents(
      machine_id TEXT NOT NULL,
      agent_id TEXT NOT NULL,
      PRIMARY KEY(machine_id, agent_id)
    ) STRICT, WITHOUT ROWID;
    ''',
  ];

  final Database _db;
  bool _closed = false;

  void _migrate() {
    final current = _db.select('PRAGMA user_version').first.columnAt(0) as int;
    if (current > _migrations.length) {
      throw StateError('lending.db was written by a newer FlutterClaw');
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

  /// The number of rows it changed.
  int run(String sql, [List<Object?> args = const []]) {
    _db.execute(sql, args);
    return _db.updatedRows;
  }

  int get lastId => _db.lastInsertRowId;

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
