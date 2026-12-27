import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

final Logger _log = Logger('fc.trash');

/// A directory where deleted things wait for 30 days.
///
/// The name of an entry starts with the time it was deleted. File times would
/// not do: moving a directory does not change them.
///
/// A link in place of the trash is never followed: commands in the sandbox can
/// make one in the workspace, and it would lead files elsewhere or empty
/// another directory.
final class Trash {
  const Trash(this.path);

  static const Duration keep = Duration(days: 30);

  final String path;

  /// Moves [entity] here and returns its new path.
  String add(FileSystemEntity entity, {required DateTime now}) {
    if (FileSystemEntity.isLinkSync(path)) Link(path).deleteSync();
    Directory(path).createSync(recursive: true);
    final stamp = now
        .toUtc()
        .toIso8601String()
        .substring(0, 19)
        .replaceAll(RegExp('[-:]'), '');
    final target = p.join(
      path,
      '${stamp}Z-${randomHex(3)}-${p.basename(entity.path)}',
    );
    entity.renameSync(target);
    return target;
  }

  /// Deletes what was added more than [keep] ago, for good. Entries that cannot
  /// be deleted are tried again next time.
  int purge({required DateTime now}) {
    final directory = Directory(path);
    if (FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.directory) {
      return 0;
    }
    var count = 0;
    for (final entry in directory.listSync(followLinks: false)) {
      final at = _deletedAt(p.basename(entry.path));
      if (at == null || now.difference(at) < keep) continue;
      try {
        entry.deleteSync(recursive: true);
        count++;
      } on FileSystemException catch (error) {
        _log.warning('Could not empty the trash: ${error.message}');
      }
    }
    return count;
  }

  static DateTime? _deletedAt(String name) {
    final match = RegExp(r'^(\d{8}T\d{6}Z)-').firstMatch(name);
    return match == null ? null : DateTime.tryParse(match[1]!);
  }
}
