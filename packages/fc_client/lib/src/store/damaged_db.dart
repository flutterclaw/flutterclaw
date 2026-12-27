import 'dart:io';

import 'package:logging/logging.dart';
import 'package:sqlite3/sqlite3.dart';

import 'client_schema.dart';

final Logger _log = Logger('fc.client.store');

/// Renames the database at [path] with its journal and returns the new path.
/// Only the latest damaged one is kept.
String setAside(String path) {
  deleteAside(path);
  final aside = '$path.damaged';
  for (final suffix in _suffixes) {
    final file = File('$path$suffix');
    if (file.existsSync()) file.renameSync('$aside$suffix');
  }
  return aside;
}

void deleteAside(String path) {
  for (final suffix in _suffixes) {
    final file = File('$path.damaged$suffix');
    if (file.existsSync()) file.deleteSync();
  }
}

const List<String> _suffixes = ['', '-wal', '-shm'];

/// Copies what can still be read of the [preciousTables] from the damaged file
/// at [path] into the empty [db].
void rescueInto(Database db, String path) {
  final Database old;
  try {
    old = sqlite3.open(path);
  } on SqliteException catch (error) {
    _log.warning('Nothing to rescue (${error.extendedResultCode})');
    return;
  }
  try {
    for (final table in preciousTables) {
      _log.info('Rescued ${_copy(old, db, table)} rows of $table');
    }
  } finally {
    old.close();
  }
}

int _copy(Database from, Database to, String table) {
  var copied = 0;
  try {
    final statement = from.prepare('SELECT * FROM $table');
    try {
      final rows = statement.iterateWith(const StatementParameters([]));
      while (rows.moveNext()) {
        final row = rows.current;
        final names = row.keys.toList();
        final marks = List.filled(names.length, '?').join(', ');
        to.execute(
          'INSERT OR IGNORE INTO $table(${names.join(', ')}) VALUES($marks)',
          row.values,
        );
        copied++;
      }
    } finally {
      statement.close();
    }
  } on SqliteException catch (error) {
    _log.warning('$table ends early (${error.extendedResultCode})');
  }
  return copied;
}
