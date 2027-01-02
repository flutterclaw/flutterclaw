import 'dart:async';
import 'dart:io';

import 'package:meta/meta.dart';
import 'package:sqlite3/sqlite3.dart';

import 'schema.dart';

/// Somebody else has `state.db` open.
final class StateDbInUse implements Exception {
  const StateDbInUse();

  @override
  String toString() => 'state.db is in use by another connection';
}

/// The one connection to `state.db`.
///
/// It holds the lock of the file as long as it is open: a second connection,
/// from this process or another, fails with SQLITE_BUSY. The lock ends with the
/// process, however it ends.
///
/// What is committed survives the end of the process, however it ends. When the
/// phone itself loses power, the last commits before that can be missing, but
/// the file is never damaged: to be sure of each one would cost a write to the
/// flash memory for every step. Those that must not be missing are made with
/// [durable].
///
/// SQLite calls are synchronous. They run on the runtime isolate, never on the
/// UI isolate. Queries use an index and read little; only a search for a very
/// common word takes longer than a frame.
final class StateDb {
  StateDb._(this._db) {
    _db
      ..execute('PRAGMA busy_timeout = 2000')
      ..execute('PRAGMA locking_mode = EXCLUSIVE')
      ..execute('PRAGMA journal_mode = WAL')
      ..execute('PRAGMA synchronous = NORMAL')
      ..execute('PRAGMA foreign_keys = ON')
      ..execute('PRAGMA journal_size_limit = 4194304')
      ..execute('PRAGMA cache_size = -4096')
      ..execute('PRAGMA temp_store = MEMORY');
    _migrate();
  }

  factory StateDb.memory() => StateDb._(sqlite3.openInMemory());

  /// Opens the database, creating it if needed.
  ///
  /// This notices damage only where the file begins; a later statement can still
  /// run into it. [isDamage] recognises both, and [setAside] makes room for a new
  /// file.
  factory StateDb.open(String path) {
    Directory(File(path).parent.path).createSync(recursive: true);
    final db = sqlite3.open(path, vfs: fileSystem);
    try {
      return StateDb._(db);
    } on Object catch (error) {
      db.close();
      if (error is SqliteException && error.resultCode == _busy) {
        throw const StateDbInUse();
      }
      rethrow;
    }
  }

  /// Whether [error] means that the file is damaged. What failed then fails
  /// every time. A search index that lost track of its table does not count: the
  /// data is all there.
  static bool isDamage(Object error) =>
      error is SqliteException &&
      (error.resultCode == _notADatabase ||
          error.resultCode == _corrupt &&
              error.extendedResultCode != _corruptIndexOfTable);

  /// Whether [error] says nothing about the data, only that the file cannot be
  /// used right now: the phone is full, for example.
  static bool isTemporary(Object error) =>
      error is SqliteException && !isDamage(error);

  /// Whether [error] means that the phone has no space left.
  static bool isFullError(Object error) =>
      error is SqliteException && error.resultCode == _full;

  /// Moves the damaged database at [path] out of the way of a new one. It is
  /// never deleted. Returns where it is.
  static String setAside(String path) {
    final aside =
        '$path.damaged-${DateTime.now().toUtc().millisecondsSinceEpoch}';
    for (final suffix in const ['', '-wal', '-shm']) {
      final file = File('$path$suffix');
      if (file.existsSync()) file.renameSync('$aside$suffix');
    }
    return aside;
  }

  /// The name of the file system of SQLite that [StateDb.open] uses. Null is
  /// that of the phone.
  @visibleForTesting
  static String? fileSystem;

  // Result codes of SQLite.
  static const int _busy = 5;
  static const int _corrupt = 11;
  static const int _notADatabase = 26;
  static const int _corruptIndexOfTable = 267; // SQLITE_CORRUPT_VTAB

  static const int _full = 13;

  static const int _maxStatements = 128;

  final Database _db;

  /// Least recently used first.
  final Map<String, PreparedStatement> _statements = {};
  int _depth = 0;

  /// SQLite rolled the transaction back by itself, as it may on a full disk.
  /// What follows would be stored although the rest is gone.
  bool _isAborted = false;
  bool _closed = false;

  /// Whether the last write failed because the phone has no space left.
  bool get isFull => _isFull;
  bool _isFull = false;

  /// Called after [isFull] changed.
  void Function()? onSpace;

  void _setFull(bool isFull) {
    if (_isFull == isFull) return;
    _isFull = isFull;
    onSpace?.call();
  }

  /// Rows changed since the file was opened. Asked only while the phone is
  /// full: a statement that found nothing to change does not prove that there is
  /// space again.
  int get _totalChanges => _isFull
      ? _db.select('SELECT total_changes()').first.columnAt(0) as int
      : 0;

  /// Grows with everything that may have changed the data. What was read is
  /// still true while it stays the same: nobody else can open the file.
  int get revision => _revision;
  int _revision = 0;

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

  /// Calls [use] with the prepared [sql].
  ///
  /// A failure is thrown without the values of the statement: they are what the
  /// user wrote, and exceptions end up in logs.
  T _with<T>(String sql, T Function(PreparedStatement statement) use) {
    if (_isAborted) throw StateError('The transaction was rolled back.');
    try {
      var statement = _statements.remove(sql);
      if (statement == null) {
        statement = _db.prepare(sql, persistent: true);
        if (_statements.length >= _maxStatements) {
          _statements.remove(_statements.keys.first)!.close();
        }
      }
      _statements[sql] = statement;
      if (statement.isReadOnly) return use(statement);
      _revision++;
      final before = _totalChanges;
      final result = use(statement);
      if (_depth == 0 && _totalChanges > before) _setFull(false);
      return result;
    } on SqliteException catch (error, stack) {
      _isAborted = _depth > 0 && _db.autocommit;
      if (isFullError(error)) _setFull(true);
      Error.throwWithStackTrace(
        SqliteException(
          extendedResultCode: error.extendedResultCode,
          message: error.message,
          explanation: error.explanation,
          operation: error.operation,
          causingStatement: error.causingStatement,
        ),
        stack,
      );
    }
  }

  ResultSet select(String sql, [List<Object?> args = const []]) =>
      _with(sql, (statement) => statement.select(args));

  Row? selectOne(String sql, [List<Object?> args = const []]) {
    final rows = select(sql, args);
    return rows.isEmpty ? null : rows.first;
  }

  /// Runs a statement and returns how many rows it changed.
  int run(String sql, [List<Object?> args = const []]) {
    _with(sql, (statement) => statement.execute(args));
    return _db.updatedRows;
  }

  /// Runs an INSERT and returns the row id.
  int insert(String sql, List<Object?> args) {
    _with(sql, (statement) => statement.execute(args));
    return _db.lastInsertRowId;
  }

  /// How SQLite carries out each statement used so far. For tests.
  Map<String, List<String>> get queryPlans => {
    for (final MapEntry(key: sql, value: statement) in _statements.entries)
      sql: [
        for (final row in _db.select(
          'EXPLAIN QUERY PLAN $sql',
          List.filled(statement.parameterCount, null),
        ))
          row['detail'] as String,
      ],
  };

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
    final before = _totalChanges;
    _db.execute('BEGIN IMMEDIATE');
    _depth++;
    try {
      final result = body();
      assert(result is! Future, 'A transaction must be synchronous');
      _db.execute('COMMIT');
      if (_totalChanges > before) _setFull(false);
      return result;
    } catch (error) {
      if (isFullError(error)) _setFull(true);
      if (!_db.autocommit) _db.execute('ROLLBACK');
      _revision++;
      rethrow;
    } finally {
      _depth--;
      _isAborted = false;
    }
  }

  /// Like [transaction], and still there after the phone has lost its power, with
  /// everything before it. For what somebody outside of the phone hears of, or
  /// what must not happen twice. Within another transaction it is only as safe
  /// as that one.
  T durable<T>(T Function() body) {
    if (_depth > 0) return transaction(body);
    _db.execute('PRAGMA synchronous = FULL');
    try {
      return transaction(body);
    } finally {
      _db.execute('PRAGMA synchronous = NORMAL');
    }
  }

  /// Like [transaction], and what is deleted or replaced is also gone from the
  /// file. Otherwise it stays there until its place is needed.
  T erasing<T>(T Function() body) {
    _db.execute('PRAGMA secure_delete = ON');
    try {
      return transaction(body);
    } finally {
      _db.execute('PRAGMA secure_delete = OFF');
    }
  }

  /// Moves the write-ahead log into the main file. Cheap; call it when the app
  /// goes to the background.
  void checkpoint() => _db.execute('PRAGMA wal_checkpoint(PASSIVE)');

  /// Refreshes the statistics of the query planner, when they are out of date.
  void optimize() => _db.execute('PRAGMA optimize');

  /// In a copy, until the runtime has settled what was under way in it.
  static const String copyMark = 'store.is_copy';

  /// Copies the database to the new file [path] while it stays in use. What is
  /// written meanwhile gets into the copy, and the copy says that it is one,
  /// with [copyMark]. Cancelling the stream or closing the
  /// database ends it; the file is then worthless. Damage is copied without an
  /// error: [isSoundDatabase] finds it.
  Stream<double> copyTo(String path) async* {
    final target = sqlite3.open(path);
    try {
      target.execute('PRAGMA synchronous = NORMAL');
      yield* _db.backup(target, nPage: _pagesPerStep);
      target.execute(
        "INSERT OR REPLACE INTO state_meta (key, value) VALUES (?, '1')",
        [copyMark],
      );
      // One file is easier to handle than one with a log.
      target.execute('PRAGMA journal_mode = DELETE');
    } on SqliteException catch (error) {
      // Every page is there. What can still be read of it is worth keeping.
      if (!isDamage(error)) rethrow;
    } finally {
      target.close();
    }
  }

  /// 4 MB with the usual size of a page: a few milliseconds of work before
  /// others have their turn.
  static const int _pagesPerStep = 1024;

  void close() {
    if (_closed) return;
    _closed = true;
    onSpace = null;
    for (final statement in _statements.values) {
      statement.close();
    }
    _statements.clear();
    _db.close();
  }
}

/// Whether the file at [path] is a database of the runtime without damage. This
/// reads all of it, and takes in a log that lies beside it.
bool isSoundDatabase(String path) {
  final db = sqlite3.open(path);
  try {
    // SQLite takes an empty file for a database without tables.
    return db.userVersion > 0 &&
        db.select('PRAGMA quick_check(1)').single.columnAt(0) == 'ok';
  } on SqliteException catch (error) {
    if (!StateDb.isDamage(error)) rethrow;
    return false;
  } finally {
    db.close();
  }
}
