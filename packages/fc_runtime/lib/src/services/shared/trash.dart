import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import 'trash_notes.dart';

final Logger _log = Logger('fc.trash');

/// A directory where deleted things wait for 30 days, and what files said before
/// an agent changed them.
///
/// The name of an entry starts with the time it came here. File times would
/// not do: moving a directory does not change them.
///
/// A link in place of the trash is never followed: commands in the sandbox can
/// make one in the workspace, and it would lead files elsewhere or empty
/// another directory.
final class Trash {
  const Trash(this.path);

  static const Duration keep = Duration(days: 30);

  /// How many earlier versions of one file are kept, and how much space those of
  /// all files may take. The oldest go first.
  static const int maxVersions = 20;
  static const int maxVersionBytes = 50 * 1024 * 1024;

  final String path;

  TrashNotes get _notes => TrashNotes(path);

  /// Moves [entity] here and returns its new path. [from] is where it goes when
  /// it is taken back. With [isVersion] something else takes its place.
  String add(
    FileSystemEntity entity, {
    required DateTime now,
    String? from,
    bool isVersion = false,
  }) {
    _open();
    final name = _nameFor(entity.path, now);
    if (from != null) {
      try {
        _notes.add(name, {'from': from, if (isVersion) 'version': true});
      } on FileSystemException catch (error) {
        // Without the note it comes back to the first folder. Deleting works
        // also on a phone that is full.
        _log.warning('A place was not noted: ${error.osError?.errorCode}');
      }
    }
    final target = p.join(path, name);
    entity.renameSync(target);
    return target;
  }

  /// Keeps [bytes], which the file [from] says until it is changed now, and
  /// returns the name of the entry.
  ///
  /// A routine can write a file every few minutes. Of what it replaces
  /// ([byRoutine]), one version of each file is kept a day; null when there is
  /// one already.
  String? keepVersion(
    List<int> bytes, {
    required String from,
    required DateTime now,
    bool byRoutine = false,
  }) {
    _open();
    final versions = _versions();
    if (byRoutine &&
        versions.any(
          (it) =>
              it.byRoutine &&
              it.from == from &&
              now.difference(it.at).abs() < const Duration(days: 1),
        )) {
      return null;
    }
    final name = _nameFor(from, now);
    // Only a complete copy gets the name of an entry. What a crash leaves of it
    // is deleted after 30 days like everything here.
    final copy = File(p.join(path, '${_stampOf(now)}-${randomHex(8)}.tmp'));
    try {
      copy
        ..createSync(exclusive: true)
        ..writeAsBytesSync(bytes, flush: true);
      _notes.add(name, {
        'from': from,
        'version': true,
        if (byRoutine) 'routine': true,
      });
      copy.renameSync(p.join(path, name));
    } on FileSystemException {
      if (copy.existsSync()) copy.deleteSync();
      rethrow;
    }
    _thinOut(versions, from: from, added: bytes.length);
    return name;
  }

  void _open() {
    if (FileSystemEntity.isLinkSync(path)) Link(path).deleteSync();
    Directory(path).createSync(recursive: true);
  }

  /// The earlier versions of files, oldest first.
  List<_Version> _versions() {
    final notes = _notes.read();
    return [
      for (final entry in Directory(path).listSync(followLinks: false))
        if (entry is File)
          if (notes.object(p.basename(entry.path)) case final note?
              when note.flag('version'))
            if (_cameAt(p.basename(entry.path)) case final at?)
              (
                file: entry,
                at: at,
                from: note.str('from'),
                byRoutine: note.flag('routine'),
              ),
    ]..sort((a, b) => a.at.compareTo(b.at));
  }

  /// Makes room for a version of [from] with [added] bytes beside [versions].
  void _thinOut(
    List<_Version> versions, {
    required String from,
    required int added,
  }) {
    var count = versions.where((it) => it.from == from).length + 1;
    var total = versions.fold(
      added,
      (sum, it) => sum + it.file.statSync().size,
    );
    for (final version in versions) {
      final isTooMany = version.from == from && count > maxVersions;
      if (!isTooMany && total <= maxVersionBytes) continue;
      try {
        final bytes = version.file.statSync().size;
        version.file.deleteSync();
        total -= bytes;
        if (version.from == from) count--;
      } on FileSystemException catch (error) {
        _log.warning('An old version stays: ${error.osError?.errorCode}');
      }
    }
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
      final at = _cameAt(p.basename(entry.path));
      if (at == null || now.difference(at) < keep) continue;
      try {
        entry.deleteSync(recursive: true);
        count++;
      } on FileSystemException catch (error) {
        _log.warning('Could not empty the trash: ${error.message}');
      }
    }
    if (count > 0) _tidyNotes();
    return count;
  }

  /// The names of files that are gone do not stay either.
  void _tidyNotes() {
    try {
      _notes.tidy();
    } on FileSystemException catch (error) {
      _log.warning('Old notes stay: ${error.osError?.errorCode}');
    }
  }

  static String _stampOf(DateTime now) =>
      '${now.toUtc().toIso8601String().substring(0, 19).replaceAll(RegExp('[-:]'), '')}Z';

  static String _nameFor(String path, DateTime now) =>
      '${_stampOf(now)}-${randomHex(3)}-${_shortened(p.basename(path))}';

  /// A name can have 255 bytes, and here something comes in front of it.
  static String _shortened(String name) {
    const limit = 200;
    if (utf8.encode(name).length <= limit) return name;
    final extension = p.extension(name);
    final end = utf8.encode(extension).length <= 20 ? extension : '';
    final stem = StringBuffer();
    var size = utf8.encode(end).length;
    for (final rune in name.runes) {
      final letter = String.fromCharCode(rune);
      size += utf8.encode(letter).length;
      if (size > limit) break;
      stem.write(letter);
    }
    return '$stem$end';
  }

  static DateTime? _cameAt(String name) {
    final match = RegExp(r'^(\d{8}T\d{6}Z)-').firstMatch(name);
    return match == null ? null : DateTime.tryParse(match[1]!);
  }
}

typedef _Version = ({File file, DateTime at, String? from, bool byRoutine});
