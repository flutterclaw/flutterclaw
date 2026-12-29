import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../store/codec.dart';
import '../store/cron_store.dart';
import '../store/ledger_store.dart';
import '../store/message_store.dart';
import '../store/rule_store.dart';
import '../store/session_store.dart';
import '../store/state_db.dart';

final Logger _log = Logger('fc.migration');

/// The data directory while it is being made, under a temporary name.
///
/// It has the connection to `state.db` itself, because imported conversations
/// need states that no service of the runtime sets.
final class NewHome {
  NewHome._(this.path, this.db, StoreCodec codec)
    : sessions = SessionStore(db, codec),
      messages = MessageStore(db, codec),
      cron = CronStore(db),
      rules = RuleStore(db),
      meta = MetaStore(db);

  /// Starts [path] from nothing.
  factory NewHome.create(String path) {
    discard(path);
    Directory(path).createSync(recursive: true);
    // Until the directory has its name, this file is worth nothing after a
    // crash. So it needs no log and no waiting for the disk, only [close] does.
    final db = StateDb.open(p.join(path, 'state.db'))
      ..select('PRAGMA synchronous = OFF')
      ..select('PRAGMA journal_mode = MEMORY');
    return NewHome._(path, db, StoreCodec(path));
  }

  /// Where the home of [home] is built. Next to it, so that a rename is enough
  /// to put it in its place.
  static String temporaryFor(String home) =>
      '${p.normalize(p.absolute(home))}.from-version-1';

  /// Deletes what an interrupted migration left behind.
  static void discard(String path) {
    switch (FileSystemEntity.typeSync(path, followLinks: false)) {
      case FileSystemEntityType.notFound:
        break;
      case FileSystemEntityType.directory:
        Directory(path).deleteSync(recursive: true);
      case FileSystemEntityType.link:
        Link(path).deleteSync();
      default:
        File(path).deleteSync();
    }
  }

  final String path;
  final StateDb db;
  final SessionStore sessions;
  final MessageStore messages;
  final CronStore cron;
  final RuleStore rules;
  final MetaStore meta;

  String agentHome(String agentId) => p.join(path, 'agents', agentId);

  /// Lets go of the database after a failure.
  void abandon() {
    try {
      db.close();
    } on SqliteException catch (error) {
      _log.warning('state.db did not close: ${error.resultCode}');
    }
  }

  /// Writes everything to the disk. The directory may be renamed afterwards.
  Future<void> close() async {
    db
      ..optimize()
      ..close();
    final file = await File(p.join(path, 'state.db'))
        .open(mode: FileMode.append);
    try {
      // Takes a while when the database is large.
      await file.flush();
    } finally {
      await file.close();
    }
  }
}
