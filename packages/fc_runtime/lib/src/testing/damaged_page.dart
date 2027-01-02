import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

/// Overwrites the first page of a table or an index, as failing flash memory
/// may do. The database is closed.
void damagePageOf(String name, String path) {
  final db = sqlite3.open(path);
  final page =
      db.select('SELECT rootpage FROM sqlite_master WHERE name = ?', [
            name,
          ]).single['rootpage']!
          as int;
  final size = db.select('PRAGMA page_size').single.columnAt(0) as int;
  db.close();
  File(path).openSync(mode: FileMode.append)
    ..setPositionSync((page - 1) * size)
    ..writeFromSync(List.filled(size, 0xAA))
    ..closeSync();
}
