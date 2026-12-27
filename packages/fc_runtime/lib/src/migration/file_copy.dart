import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import 'legacy_files.dart';
import 'migration_progress.dart';

final Logger _log = Logger('fc.migration');

/// Copies files of version 1 into the new home, with their times.
final class FileCopy {
  const FileCopy(this._files, this._pace);

  /// Deeper than anybody nests directories, and less than a stack can take.
  static const int _maxDepth = 64;

  final LegacyFiles _files;
  final Pace _pace;

  /// Copies what is in [source], except the entries with a path in [skip]. Links
  /// are left out, because they could point anywhere.
  Future<void> directory(
    String source,
    String target, {
    Set<String> skip = const {},
    int depth = 0,
  }) async {
    if (depth > _maxDepth) return;
    for (final entry in _files.list(source)) {
      if (skip.contains(entry.path)) continue;
      final to = p.join(target, p.basename(entry.path));
      if (entry.isDirectory) {
        await directory(entry.path, to, skip: skip, depth: depth + 1);
      } else {
        await file(entry.path, to);
      }
    }
  }

  Future<void> file(String source, String target) async {
    Directory(p.dirname(target)).createSync(recursive: true);
    final copy = File(target);
    final sink = await copy.open(mode: FileMode.writeOnly);
    try {
      await _files.read(source, (chunk) async {
        await sink.writeFrom(chunk);
        await _pace.breathe();
      });
      await sink.flush();
    } finally {
      await sink.close();
    }
    final modified = _files.modifiedAt(source);
    if (modified == null) return;
    try {
      copy.setLastModifiedSync(modified);
    } on FileSystemException catch (error) {
      _log.fine('No time was set: ${error.osError?.errorCode}');
    }
  }
}
