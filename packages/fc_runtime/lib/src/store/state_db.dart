import 'dart:io';

import 'package:logging/logging.dart';
import 'package:sqlite3/sqlite3.dart';

import 'schema.dart';

final Logger _log = Logger('fc.store');

/// The one connection to `state.db`.
///
/// SQLite calls are synchronous. They run on the runtime isolate, never on the
/// UI isolate, and each takes well under a millisecond because every query uses
/// an index and is limited.
final class StateDb {
  StateDb._(this._db, {this.quarantinedPath}) {
    _db
      ..execute('PRAGMA journal_mode = WAL')
      ..execute('PRAGMA synchronous = NORMAL')
      ..execute('PRAGMA foreign_keys = ON')
      ..execute('PRAGMA busy_timeout = 2000')
      ..execute('PRAGMA journal_size_limit = 4194304')
      ..execute('PRAGMA cache_size = -4096')
      ..execute('PRAGMA temp_store = MEMORY');
    _migrate();
  }

  factory StateDb.memory() => StateDb._(sqlite3.openInMemory());

  /// Opens the database, creating it if needed.
  ///
  /// A file that SQLite cannot read is set aside, never deleted, and a new one
  /// is started; [quarantinedPath] then says where the old one is.
  factory StateDb.open(String path) {
    Directory(File(path).parent.path).createSync(recursive: true);
    try {
      return StateDb._(sqlite3.open(path));
    } on SqliteException catch (error, stack) {
      if (!_isCorruption(error)) rethrow;
      final aside =
          '$path.damaged-${DateTime.now().toUtc().millisecondsSinceEpoch}';
      _log.severe('state.db is damaged, moved to $aside', error, stack);
      for (final suffix in const ['', '-wal', '-shm']) {
        final file = File('$path$suffix');
        if (file.existsSync()) file.renameSync('$aside$suffix');
      }
      return StateDb._(sqlite3.open(path), quarantinedPath: aside);
    }
  }

  /// SQLITE_CORRUPT and SQLITE_NOTADB.
  static bool _isCorruption(SqliteException error) =>
      error.resultCode == 11 || error.resultCode == 26;

  static const int _maxStatements = 128;

  final Database _db;

  /// Where a damaged database was moved to when this one was opened.
  final String? quarantinedPath;

  /// Least recently used first.
  final Map<String, PreparedStatement> _statements = {};
  int _depth = 0;
  bool _closed = false;

  int get schemaVersion =>
      _db.select('PRAGMA user_version').first.columnAt(0) as int;

  void _migrate() {
    final current = schemaVersion;
    if (current > migrations.length) {
      throw StateError(
        'state.db has version $current but this app only knows version '
        '${migrations.length}. It was written by a newer FlutterClaw.',
      );
    }
    for (var version = current; version < migrations.length; version++) {
      transaction(() {
        for (final statement in migrations[version]) {
          _db.execute(statement);
        }
        _db.execute('PRAGMA user_version = ${version + 1}');
      });
    }
  }

  PreparedStatement _prepare(String sql) {
    var statement = _statements.remove(sql);
    if (statement == null) {
      statement = _db.prepare(sql, persistent: true);
      if (_statements.length >= _maxStatements) {
        _statements.remove(_statements.keys.first)!.close();
      }
    }
    return _statements[sql] = statement;
  }

  ResultSet select(String sql, [List<Object?> args = const []]) =>
      _prepare(sql).select(args);

  Row? selectOne(String sql, [List<Object?> args = const []]) {
    final rows = _prepare(sql).select(args);
    return rows.isEmpty ? null : rows.first;
  }

  /// Runs a statement and returns how many rows it changed.
  int run(String sql, [List<Object?> args = const []]) {
    _prepare(sql).execute(args);
    return _db.updatedRows;
  }

  /// Runs an INSERT and returns the row id.
  int insert(String sql, List<Object?> args) {
    _prepare(sql).execute(args);
    return _db.lastInsertRowId;
  }

  /// Runs [body] atomically. Calls nest: only the outermost one commits. [body]
  /// must be synchronous, or other work would end up in the transaction.
  T transaction<T>(T Function() body) {
    if (_depth > 0) {
      _depth++;
      try {
        return body();
      } finally {
        _depth--;
      }
    }
    _db.execute('BEGIN IMMEDIATE');
    _depth++;
    try {
      final result = body();
      assert(result is! Future, 'A transaction must be synchronous');
      _db.execute('COMMIT');
      return result;
    } catch (_) {
      if (!_db.autocommit) _db.execute('ROLLBACK');
      rethrow;
    } finally {
      _depth--;
    }
  }

  /// Moves the write-ahead log into the main file. Cheap; call it when the app
  /// goes to the background.
  void checkpoint() => _db.execute('PRAGMA wal_checkpoint(PASSIVE)');

  /// Refreshes the statistics of the query planner, when they are out of date.
  void optimize() => _db.execute('PRAGMA optimize');

  void close() {
    if (_closed) return;
    _closed = true;
    for (final statement in _statements.values) {
      statement.close();
    }
    _statements.clear();
    _db.close();
  }
}
