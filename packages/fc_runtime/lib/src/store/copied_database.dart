import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import 'attachment_store.dart';
import 'state_db.dart';

/// Takes what was deleted out of the copy at [path], which nobody else uses.
/// SQLite keeps it in free pages, and the search indexes keep its words until
/// they are merged. This reads and writes all of it, and needs room for a second
/// copy. The copy is worthless when it fails.
///
/// Returns the hashes of the files in `media/` that the copy needs.
Set<String> removeDeletedFrom(String path) {
  final cleaned = '$path.cleaned';
  final db = sqlite3.open(path);
  final Set<String> needed;
  try {
    db
      ..execute('PRAGMA journal_mode = OFF')
      ..execute('PRAGMA synchronous = OFF');
    needed = AttachmentStore.hashesNeededIn(db.select);
    // The name of a file tells something about the chat it was sent in.
    db.execute(
      'DELETE FROM attachments '
      'WHERE sha256 NOT IN (SELECT value FROM json_each(?))',
      [jsonEncode(needed.toList())],
    );
    final indexes = db.select(
      'SELECT name FROM sqlite_master '
      "WHERE sql LIKE 'CREATE VIRTUAL TABLE%USING fts5%'",
    );
    for (final row in indexes) {
      final index = row['name'] as String;
      db.execute("INSERT INTO $index ($index) VALUES ('optimize')");
    }
    // Without INTO, the new database is made in memory first.
    db.execute('VACUUM INTO ?', [cleaned]);
  } finally {
    db.close();
  }
  File(cleaned).renameSync(path);
  return needed;
}

/// Moves the damaged copy at [path] aside, like the runtime does with its own
/// database, and puts an empty one in its place. Returns where the damaged one
/// is: a runtime that starts with both tells of it in `ClawRuntime.data`.
String replaceDamagedCopy(String path) {
  final aside = StateDb.setAside(path);
  StateDb.open(path).close();
  return aside;
}
