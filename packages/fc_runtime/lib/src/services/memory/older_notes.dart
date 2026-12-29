import 'dart:io';

import 'package:path/path.dart' as p;

import '../shared/atomic_file.dart';

/// A file with notes. [day] is null when its name says none.
typedef NotesFile = ({String name, DateTime? day});

/// The notes that an agent has as files in its workspace, besides the few in its
/// memory. Version 1 wrote one for each day.
final class OlderNotes {
  OlderNotes(String workspace) : _path = p.join(workspace, folder);

  /// In the workspace.
  static const String folder = 'memory';

  /// Whoever has more in one file did not write notes.
  static const int _maxBytes = 1024 * 1024;

  /// There can be several of one day.
  static final RegExp _day = RegExp(r'^\d{4}-\d{2}-\d{2}(?=(?:-\d+)?\.md$)');

  final String _path;

  /// By name, so those of single days are in their order. A link counts as
  /// absent, because it could lead to the memory of somebody else.
  List<NotesFile> get files {
    try {
      if (FileSystemEntity.typeSync(_path, followLinks: false) !=
          FileSystemEntityType.directory) {
        return const [];
      }
      return [
        for (final entry in Directory(_path).listSync(followLinks: false))
          if (entry is File && entry.path.endsWith('.md'))
            _named(p.basename(entry.path)),
      ]..sort((a, b) => a.name.compareTo(b.name));
    } on FileSystemException {
      return const []; // Not readable, or deleted meanwhile.
    }
  }

  static NotesFile _named(String name) {
    final text = _day.firstMatch(name)?[0];
    final day = text == null ? null : DateTime.tryParse('${text}T00:00:00Z');
    // Dart takes the 31st of February for a day in March.
    final isDay = day != null && day.toIso8601String().startsWith(text!);
    return (name: name, day: isDay ? day : null);
  }

  /// What [file] says. Empty when it cannot be read.
  String read(NotesFile file) {
    final path = p.join(_path, file.name);
    try {
      return File(path).lengthSync() > _maxBytes
          ? ''
          : readRegularText(path) ?? '';
    } on FileSystemException {
      return '';
    }
  }
}
