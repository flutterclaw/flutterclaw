import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import 'migration_failure.dart';

final Logger _log = Logger('fc.migration');

/// A file or directory in the data of version 1.
typedef LegacyEntry = ({String path, bool isDirectory});

/// Read-only access to the data directory of version 1.
///
/// Paths are relative and use `/`. Nothing here follows a link or leaves the
/// directory, and nothing throws because of what it finds: what cannot be read
/// counts as missing and is reported to [onUnreadable].
final class LegacyFiles {
  LegacyFiles._(this._root, this._onUnreadable);

  /// Null when there is no such directory.
  static LegacyFiles? open(
    String directory, {
    required void Function(String path) onUnreadable,
  }) {
    try {
      final root = Directory(directory);
      if (!root.existsSync()) return null;
      return LegacyFiles._(root.resolveSymbolicLinksSync(), onUnreadable);
    } on FileSystemException catch (error) {
      throw _obstacle(error);
    }
  }

  final String _root;
  final void Function(String path) _onUnreadable;

  /// Directories that were found to be real ones.
  final Set<String> _checked = {};

  /// The place of [path] on the disk, or null when [path] leads out of the
  /// directory or through a link.
  String? _resolve(String path) {
    if (path.contains('\u0000') || path.contains(r'\')) return null;
    final parts = path.split('/').where((part) => part.isNotEmpty).toList();
    if (path.startsWith('/') || parts.any((it) => it == '.' || it == '..')) {
      return null;
    }
    var at = _root;
    for (var i = 0; i < parts.length - 1; i++) {
      at = p.join(at, parts[i]);
      if (_checked.contains(at)) continue;
      if (_typeOf(at) != FileSystemEntityType.directory) return null;
      _checked.add(at);
    }
    return parts.isEmpty ? at : p.join(at, parts.last);
  }

  static FileSystemEntityType _typeOf(String path) =>
      FileSystemEntity.typeSync(path, followLinks: false);

  bool isFile(String path) => _isType(path, FileSystemEntityType.file);

  bool isDirectory(String path) =>
      _isType(path, FileSystemEntityType.directory);

  bool _isType(String path, FileSystemEntityType type) {
    final place = _resolve(path);
    if (place == null) return false;
    try {
      return _typeOf(place) == type;
    } on FileSystemException {
      return false;
    }
  }

  /// Size in bytes, or 0.
  int sizeOf(String path) {
    final place = _resolve(path);
    if (place == null) return 0;
    try {
      return File(place).lengthSync();
    } on FileSystemException {
      return 0;
    }
  }

  DateTime? modifiedAt(String path) {
    final place = _resolve(path);
    if (place == null) return null;
    try {
      return File(place).lastModifiedSync().toUtc();
    } on FileSystemException {
      return null;
    }
  }

  /// Regular files and directories in [path], sorted by name.
  List<LegacyEntry> list(String path) {
    final place = _resolve(path);
    if (place == null || !isDirectory(path)) return const [];
    try {
      return [
        for (final entry in Directory(place).listSync(followLinks: false))
          if (entry is File || entry is Directory)
            // Pipes and sockets come as files too, and reading them would wait
            // for ever.
            if (entry is Directory ||
                _typeOf(entry.path) == FileSystemEntityType.file)
              (
                path: path.isEmpty
                    ? p.basename(entry.path)
                    : '$path/${p.basename(entry.path)}',
                isDirectory: entry is Directory,
              ),
      ]..sort((a, b) => a.path.compareTo(b.path));
    } on FileSystemException catch (error) {
      _unreadable(path, error);
      return const [];
    }
  }

  /// The text of a file, or null when it is missing or cannot be read. Bytes
  /// that are not UTF-8 become the replacement character.
  String? readText(String path, {int maxBytes = 8 * 1024 * 1024}) {
    if (!isFile(path)) return null;
    final place = _resolve(path)!;
    try {
      final file = _open(place);
      try {
        final size = file.lengthSync();
        final bytes = file.readSync(size < maxBytes ? size : maxBytes);
        if (size > maxBytes) _unreadable(path, null);
        return utf8.decode(bytes, allowMalformed: true);
      } finally {
        file.closeSync();
      }
    } on FileSystemException catch (error) {
      _unreadable(path, error);
      return null;
    }
  }

  /// The first line of a file, or null when it cannot be read or is longer than
  /// what is at the beginning of a conversation.
  String? readFirstLine(String path) {
    if (!isFile(path)) return null;
    try {
      final file = _open(_resolve(path)!);
      try {
        final start = utf8.decode(file.readSync(4096), allowMalformed: true);
        final end = start.indexOf('\n');
        return end < 0 ? null : start.substring(0, end);
      } finally {
        file.closeSync();
      }
    } on FileSystemException catch (error) {
      _unreadable(path, error);
      return null;
    }
  }

  /// The JSON object or list in [path]. Version 1 replaced such files by way of
  /// a copy named `.bak`, which stands in for a file that is damaged or missing.
  ({Object? value, bool isDamaged}) readJson(String path) {
    var isDamaged = false;
    for (final candidate in [path, '$path.bak']) {
      final text = readText(candidate, maxBytes: 64 * 1024 * 1024);
      if (text == null) continue;
      try {
        final value = jsonDecode(
          text.startsWith('\uFEFF') ? text.substring(1) : text,
        );
        if (value is Map || value is List) {
          return (value: value, isDamaged: isDamaged);
        }
      } on FormatException {
        // The copy may do.
      }
      isDamaged = true;
    }
    return (value: null, isDamaged: isDamaged);
  }

  /// The bytes of a file, chunk by chunk. Ends early, with a report, when the
  /// file cannot be read to its end. Returns whether all of it was read.
  Future<bool> read(
    String path,
    Future<void> Function(Uint8List chunk) onChunk, {
    int chunkSize = 256 * 1024,
  }) async {
    if (!isFile(path)) return false;
    final place = _resolve(path)!;
    RandomAccessFile? file;
    try {
      while (true) {
        final Uint8List chunk;
        try {
          final opened = file ?? _open(place);
          file = opened;
          chunk = await opened.read(chunkSize);
        } on FileSystemException catch (error) {
          _unreadable(path, error);
          return false;
        }
        if (chunk.isEmpty) return true;
        await onChunk(chunk);
      }
    } finally {
      try {
        file?.closeSync();
      } on FileSystemException catch (error) {
        _log.warning('A file did not close: ${error.osError?.errorCode}');
      }
    }
  }

  /// Fails when the phone does not let anybody read its files now. A single
  /// file that cannot be read is damage; the settings or the whole directory
  /// mean that the phone was not unlocked yet.
  void requireAccess() {
    try {
      Directory(_root).listSync(followLinks: false);
      final sessions = _resolve('workspace/sessions');
      if (sessions != null &&
          _typeOf(sessions) == FileSystemEntityType.directory) {
        Directory(sessions).listSync(followLinks: false);
      }
      final config = p.join(_root, 'config.json');
      if (_typeOf(config) == FileSystemEntityType.file) {
        _open(config).closeSync();
      }
    } on FileSystemException catch (error) {
      throw _obstacle(error);
    }
  }

  static MigrationPostponed _obstacle(FileSystemException error) =>
      postponementFor(error)!;

  /// Reading fails now and then for no lasting reason, so it is tried twice.
  static RandomAccessFile _open(String place) {
    try {
      return File(place).openSync();
    } on FileSystemException {
      return File(place).openSync();
    }
  }

  void _unreadable(String path, FileSystemException? error) {
    _log.warning(
      'A file of version 1 cannot be read completely '
      '(${error?.osError?.errorCode ?? 'too large'})',
    );
    _onUnreadable(path);
  }
}

/// [value] as a list of objects; what is not an object is left out.
List<JsonMap> objectsIn(Object? value) => [
  if (value is List<Object?>)
    for (final item in value) ?asJsonMap(item),
];

/// A time as version 1 wrote it: local, in ISO 8601, without an offset.
DateTime? legacyTime(Object? value) => switch (value) {
  final String text => _plausible(DateTime.tryParse(text)?.toUtc()),
  // As a double, because the smallest integer has no positive one.
  final num number when number.toDouble().abs() < 8e15 => _plausible(
    DateTime.fromMillisecondsSinceEpoch(number.toInt(), isUtc: true),
  ),
  _ => null,
};

DateTime? _plausible(DateTime? time) =>
    time == null || time.year < 2000 || time.year > 2200 ? null : time;
