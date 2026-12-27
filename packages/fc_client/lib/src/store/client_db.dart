import 'dart:io';

import 'package:logging/logging.dart';
import 'package:sqlite3/sqlite3.dart';

import 'client_schema.dart';
import 'damaged_db.dart';

final Logger _log = Logger('fc.client.store');

/// The one connection to `client.db`, which holds what this phone knows of its
/// machines and the messages that are on their way to them.
///
/// Keys never reach it. Results are read completely before they are returned,
/// so no statement stays open between two calls.
final class ClientDb {
  ClientDb._(this._path) : _db = _open(_path) {
    try {
      _prepare();
    } on SqliteException catch (error, stack) {
      if (!_isDamage(error)) rethrow;
      _replace(error, stack);
    }
  }

  factory ClientDb.memory() => ClientDb._(null);

  /// Opens the database, creating it if needed. A damaged file is set aside and
  /// replaced, now or whenever the damage shows; machines and unsent messages
  /// that can still be read are taken over.
  factory ClientDb.open(String path) {
    File(path).parent.createSync(recursive: true);
    return ClientDb._(path);
  }

  final String? _path;
  Database _db;
  bool _isBusy = false;
  bool _isClosed = false;

  bool get isClosed => _isClosed;

  static Database _open(String? path) =>
      path == null ? sqlite3.openInMemory() : sqlite3.open(path);

  /// SQLITE_CORRUPT and SQLITE_NOTADB.
  static bool _isDamage(SqliteException error) =>
      error.resultCode == 11 || error.resultCode == 26;

  void _prepare() {
    _db
      ..execute('PRAGMA auto_vacuum = INCREMENTAL')
      ..execute('PRAGMA journal_mode = WAL')
      ..execute('PRAGMA synchronous = NORMAL')
      ..execute('PRAGMA busy_timeout = 2000')
      // What is deleted is overwritten where that costs nothing; [erase] does
      // the rest.
      ..execute('PRAGMA secure_delete = FAST')
      ..execute('PRAGMA journal_size_limit = 1048576')
      ..execute('PRAGMA cache_size = -512');
    migrateClientDb(_db);
  }

  List<Row> select(String sql, [List<Object?> args = const []]) =>
      _withRepair(() => _db.select(sql, args).toList());

  Row? selectOne(String sql, [List<Object?> args = const []]) =>
      select(sql, args).firstOrNull;

  /// Returns the number of rows that changed.
  int run(String sql, [List<Object?> args = const []]) => _withRepair(() {
    _db.execute(sql, args);
    return _db.updatedRows;
  });

  /// Runs [body] as a whole or not at all. It may run a second time, so it must
  /// change nothing but the database.
  T transaction<T>(T Function() body) => _withRepair(() {
    _db.execute('BEGIN IMMEDIATE');
    try {
      final result = body();
      _db.execute('COMMIT');
      return result;
    } catch (_) {
      if (!_db.autocommit) _db.execute('ROLLBACK');
      rethrow;
    }
  });

  /// Like [transaction], and safe on disk when it returns, even if the phone
  /// loses its power right after.
  T durable<T>(T Function() body) {
    _db.execute('PRAGMA synchronous = FULL');
    try {
      return transaction(body);
    } finally {
      _db.execute('PRAGMA synchronous = NORMAL');
    }
  }

  /// Runs [body], which deletes something private, and leaves no trace of it in
  /// the file or in one that was set aside.
  void erase(void Function() body) {
    _db.execute('PRAGMA secure_delete = ON');
    try {
      transaction(body);
      _db
        ..execute('PRAGMA incremental_vacuum')
        ..execute('PRAGMA wal_checkpoint(TRUNCATE)');
      if (_path case final path?) deleteAside(path);
    } finally {
      _db.execute('PRAGMA secure_delete = FAST');
    }
  }

  /// The outermost call repairs and tries once more, so that a transaction is
  /// repeated as a whole.
  T _withRepair<T>(T Function() work) {
    if (_isBusy) return work();
    _isBusy = true;
    try {
      return work();
    } on SqliteException catch (error, stack) {
      if (!_isDamage(error)) _rethrowBare(error, stack);
      _replace(error, stack);
      return work();
    } finally {
      _isBusy = false;
    }
  }

  /// Without the statement and its values: they are messages of the user, and
  /// errors end up in logs and reports.
  static Never _rethrowBare(SqliteException error, StackTrace stack) =>
      Error.throwWithStackTrace(
        SqliteException(
          extendedResultCode: error.extendedResultCode,
          message: error.message,
        ),
        stack,
      );

  void _replace(SqliteException error, StackTrace stack) {
    _db.close();
    final path = _path;
    final aside = path == null ? null : setAside(path);
    _log.severe(
      'client.db is damaged (${error.extendedResultCode}), kept as $aside',
      null,
      stack,
    );
    _db = _open(path);
    _prepare();
    if (aside != null) rescueInto(_db, aside);
  }

  void close() {
    if (_isClosed) return;
    _isClosed = true;
    _db.close();
  }
}
