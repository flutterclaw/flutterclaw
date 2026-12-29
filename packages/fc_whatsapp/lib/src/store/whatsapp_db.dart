import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:sqlite3/sqlite3.dart';

import '../crypto/primitives.dart';
import 'fact_store.dart';
import 'group_key_store.dart';
import 'inbox_store.dart';
import 'link_store.dart';
import 'people_store.dart';
import 'prekey_store.dart';
import 'schema.dart';
import 'sent_store.dart';
import 'session_store.dart';

final Logger _log = Logger('fc.whatsapp.store');

/// The one connection to `whatsapp.db`, which holds the link of this phone and
/// everything that the encryption between devices has to remember.
///
/// It must never be restored from a copy: keys that were used would be used
/// again, and nobody could read the messages.
final class WhatsAppDb {
  WhatsAppDb._(this._db, List<int> key) : _key = Uint8List.fromList(key) {
    if (key.length != 32) throw ArgumentError('The key needs 32 bytes');
    _db
      ..execute('PRAGMA journal_mode = WAL')
      // A key that was used before the phone lost its power must not come back.
      ..execute('PRAGMA synchronous = FULL')
      ..execute('PRAGMA busy_timeout = 2000')
      ..execute('PRAGMA secure_delete = ON')
      ..execute('PRAGMA journal_size_limit = 1048576')
      ..execute('PRAGMA cache_size = -1024');
    _migrate();
    _checkKey();
  }

  factory WhatsAppDb.memory({List<int>? key}) =>
      WhatsAppDb._(sqlite3.openInMemory(), key ?? randomBytes(32));

  /// Opens the database, creating it if needed. [key] has 32 bytes and comes
  /// from the keychain.
  ///
  /// A damaged file, and one that another key made, is set aside and a new one is
  /// started: the phone is not linked then. Only the last such file is kept.
  factory WhatsAppDb.open(String path, {required List<int> key}) {
    File(path).parent.createSync(recursive: true);
    final db = sqlite3.open(path);
    try {
      return WhatsAppDb._(db, key);
    } on Object catch (error) {
      db.close();
      final isUseless = switch (error) {
        CryptoFailure() => true,
        // SQLITE_CORRUPT and SQLITE_NOTADB.
        SqliteException(:final resultCode) =>
          resultCode == 11 || resultCode == 26,
        _ => false,
      };
      if (!isUseless) rethrow;
      _log.severe('whatsapp.db cannot be read and was set aside', error);
      for (final suffix in const ['', '-wal', '-shm']) {
        final file = File('$path$suffix');
        final aside = File('$path.damaged$suffix');
        if (aside.existsSync()) aside.deleteSync();
        if (file.existsSync()) file.renameSync(aside.path);
      }
      return WhatsAppDb._(sqlite3.open(path), key);
    }
  }

  static const _sealVersion = 1;

  final Database _db;
  final Uint8List _key;
  int _depth = 0;
  bool _closed = false;

  late final FactStore facts = FactStore(this);
  late final LinkStore link = LinkStore(this);
  late final PreKeyStore preKeys = PreKeyStore(this);
  late final SessionStore sessions = SessionStore(this);
  late final GroupKeyStore groupKeys = GroupKeyStore(this);
  late final PeopleStore people = PeopleStore(this);
  late final InboxStore inbox = InboxStore(this);
  late final SentStore sent = SentStore(this);

  bool get isClosed => _closed;

  /// Encrypts what belongs into a column named `sealed`. [table] and [row] name
  /// its place, so that nobody can move it to another one.
  Uint8List seal(String table, Object row, List<int> bytes) {
    final nonce = randomBytes(12);
    final sealed = aesGcmEncrypt(bytes, _key, nonce, aad: _place(table, row));
    return Uint8List(13 + sealed.length)
      ..[0] = _sealVersion
      ..setAll(1, nonce)
      ..setAll(13, sealed);
  }

  /// The way back. Throws a [CryptoFailure].
  Uint8List unseal(String table, Object row, Uint8List sealed) {
    if (sealed.length < 13 || sealed.first != _sealVersion) {
      throw const CryptoFailure('unknown seal');
    }
    return aesGcmDecrypt(
      Uint8List.sublistView(sealed, 13),
      _key,
      Uint8List.sublistView(sealed, 1, 13),
      aad: _place(table, row),
    );
  }

  static Uint8List _place(String table, Object row) =>
      utf8.encode('$table\n$row');

  ResultSet select(String sql, [List<Object?> args = const []]) =>
      _db.select(sql, args);

  Row? selectOne(String sql, [List<Object?> args = const []]) =>
      _db.select(sql, args).firstOrNull;

  int run(String sql, [List<Object?> args = const []]) {
    _db.execute(sql, args);
    return _db.updatedRows;
  }

  /// Runs [body], and all it writes is on the disk when this returns, or nothing
  /// of it when [body] throws.
  ///
  /// One inside another belongs to the outer one, and undoes only its own part
  /// when it throws. [body] must not wait for anything.
  T transaction<T>(T Function() body) {
    final depth = _depth;
    final (begin, commit, rollback) = depth == 0
        ? ('BEGIN IMMEDIATE', 'COMMIT', 'ROLLBACK')
        : (
            'SAVEPOINT s$depth',
            'RELEASE s$depth',
            'ROLLBACK TO s$depth; RELEASE s$depth',
          );
    _db.execute(begin);
    _depth++;
    try {
      final result = body();
      assert(result is! Future, 'A transaction cannot wait');
      _db.execute(commit);
      return result;
    } catch (_) {
      if (!_db.autocommit) _db.execute(rollback);
      rethrow;
    } finally {
      _depth = depth;
    }
  }

  /// Forgets the link and everything that belongs to it. What [then] writes takes
  /// its place in the same moment.
  void forgetEverything({void Function()? then}) {
    transaction(() {
      for (final table in whatsAppTables) {
        _db.execute('DELETE FROM $table');
      }
      _writeProof();
      then?.call();
    });
    // The old pages would stay in the log until it is written over.
    _db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _db.close();
  }

  void _migrate() {
    final current = _db.select('PRAGMA user_version').first.columnAt(0) as int;
    if (current > whatsAppMigrations.length) {
      throw StateError('whatsapp.db was written by a newer FlutterClaw');
    }
    for (
      var version = current;
      version < whatsAppMigrations.length;
      version++
    ) {
      transaction(() {
        _db
          ..execute(whatsAppMigrations[version])
          ..execute('PRAGMA user_version = ${version + 1}');
      });
    }
  }

  /// Finds out at once whether this is the key of the file.
  void _checkKey() {
    if (facts.read(_proof) == null) _writeProof();
  }

  void _writeProof() => facts.write(_proof, const [1]);

  static const _proof = 'key';
}
