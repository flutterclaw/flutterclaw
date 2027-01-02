import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:path/path.dart' as p;

/// What the names in a trash do not tell, by entry: `from`, where it was;
/// `version`, that it is what a file said before an agent changed it, and not
/// something that was deleted.
///
/// It is in a file beside the entries. Commands of the agents can write into the
/// folder, so nothing in the notes can be relied on: whoever restores something
/// checks the place like any other path.
final class TrashNotes {
  const TrashNotes(this.trash);

  /// More than this is not from us.
  static const int _maxBytes = 4 * 1024 * 1024;

  /// Path of the folder with the entries.
  final String trash;

  String get _path => p.join(trash, '.origins.json');

  JsonMap read() {
    if (FileSystemEntity.typeSync(_path, followLinks: false) !=
        FileSystemEntityType.file) {
      return const {};
    }
    final file = File(_path);
    if (file.lengthSync() > _maxBytes) return const {};
    return tryDecodeJsonObject(
          utf8.decode(file.readAsBytesSync(), allowMalformed: true),
        ) ??
        const {};
  }

  /// Notes [note] for the entry [name], which can still be on its way, and drops
  /// the notes of what is gone.
  void add(String name, JsonMap note) =>
      _write({..._ofWhatIsThere(), name: note});

  /// Drops the notes of what is gone.
  void tidy() => _write(_ofWhatIsThere());

  JsonMap _ofWhatIsThere() {
    final there = {
      for (final entry in Directory(trash).listSync(followLinks: false))
        p.basename(entry.path),
    };
    return {
      for (final MapEntry(:key, :value) in read().entries)
        if (there.contains(key)) key: value,
    };
  }

  void remove(String name) {
    final notes = read();
    if (notes.containsKey(name)) _write({...notes}..remove(name));
  }

  /// The new file must not exist yet, not even as a link, which could lead out
  /// of the workspace.
  void _write(JsonMap notes) {
    if (notes.isEmpty) {
      if (FileSystemEntity.typeSync(_path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        File(_path).deleteSync();
      }
      return;
    }
    final next = File(p.join(trash, '.origins-${randomHex(8)}.new'));
    try {
      next
        ..createSync(exclusive: true)
        ..writeAsStringSync(jsonEncode(notes), flush: true)
        ..renameSync(_path);
    } on FileSystemException {
      if (next.existsSync()) next.deleteSync();
      rethrow;
    }
  }
}
