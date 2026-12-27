import 'package:logging/logging.dart';

import 'legacy_chats.dart';
import 'legacy_files.dart';
import 'migration_failure.dart';
import 'migration_progress.dart';

final Logger _log = Logger('fc.migration');

/// How much a byte of text in a chat needs in `state.db`, with the two indexes
/// for searching. Prose needs three to four, results of tools less.
const int _perByteOfText = 4;

/// A longer line has a picture or a document in it. Those become files, which
/// are smaller than before.
const int _longestText = 64 * 1024;

const int _reserve = 32 * 1024 * 1024;

/// Throws [MigrationPostponed] when the phone has too little space for the new
/// data next to the old. When [readFreeSpace] does not know, the migration tries
/// and stops when the storage is full.
Future<void> requireSpace(
  LegacyFiles files,
  Future<int?> Function()? readFreeSpace,
  Pace pace,
) async {
  if (readFreeSpace == null) return;
  final int? free;
  try {
    free = await readFreeSpace();
  } on Object catch (error) {
    _log.warning('The free space is not known: ${error.runtimeType}');
    return;
  }
  if (free == null) return;
  final chats = await _sizeOf(files, LegacyChats.directory, pace);
  final rest = await _sizeOf(files, '', pace) - chats + _reserve;
  if (free >= chats * _perByteOfText + rest) return;
  // Large chats are mostly pictures. Only reading them tells.
  final text = await _textIn(files, pace);
  final needed = chats + text * (_perByteOfText - 1) + rest;
  if (free < needed) {
    throw MigrationPostponed(
      MigrationObstacle.storageFull,
      missingBytes: needed - free,
    );
  }
}

Future<int> _sizeOf(LegacyFiles files, String path, Pace pace) async {
  var size = 0;
  for (final entry in files.list(path)) {
    size += entry.isDirectory
        ? await _sizeOf(files, entry.path, pace)
        : files.sizeOf(entry.path);
    await pace.breathe();
  }
  return size;
}

/// How many bytes of the chats are in lines without a file.
Future<int> _textIn(LegacyFiles files, Pace pace) async {
  var text = 0;
  for (final entry in files.list(LegacyChats.directory)) {
    if (entry.isDirectory) continue;
    var line = 0;
    void endLine() {
      if (line <= _longestText) text += line;
      line = 0;
    }

    await files.read(entry.path, (chunk) async {
      var start = 0;
      while (true) {
        final end = chunk.indexOf(0x0a, start);
        if (end < 0) break;
        line += end - start;
        endLine();
        start = end + 1;
      }
      line += chunk.length - start;
      await pace.breathe();
    });
    endLine();
  }
  return text;
}
