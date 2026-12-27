import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../api/files.dart';
import '../api/trouble.dart';

final Logger _log = Logger('fc.client.files');

/// Reads the bytes of the file at [path].
typedef FileReader = Stream<List<int>> Function(String path);

/// Files of the user that were chosen and not sent: written down as JSON, with
/// copies in [directory] of those the system may take away.
///
/// The system moves the directories of an app when it updates it, so a file in
/// [directory] is remembered by its name only.
final class KeptFiles {
  /// [passing] are the directories whose content does not last: those for
  /// temporary files, caches and what pickers return.
  KeptFiles(
    this.directory, {
    Iterable<String> passing = const [],
    this._read = _readFile,
  }) : _passing = {
         for (final directory in passing) ...[
           p.normalize(directory),
           ?_resolve(directory),
         ],
       };

  /// Absolute.
  final String directory;
  final Set<String> _passing;
  final FileReader _read;

  /// Copies that are being written, or were handed back to the user, who may
  /// send them again.
  final Set<String> _inUse = {};

  /// Copies that were made for drafts, by the id and the path of the original.
  final Map<(String, String), String> _ofOriginals = {};
  final List<bool Function(String copy)> _owners = [];

  static Stream<List<int>> _readFile(String path) => File(path).openRead();

  /// A directory can have two names, as `/var` and `/private/var` on iOS.
  static String? _resolve(String directory) {
    try {
      return Directory(directory).resolveSymbolicLinksSync();
    } on FileSystemException {
      return null;
    }
  }

  String pathOf(String copy) => p.join(directory, copy);

  /// The name of the copy at [path], or null if the file is somewhere else.
  String? copyAt(String path) =>
      p.equals(p.dirname(path), directory) ? p.basename(path) : null;

  /// The name of the copy of [file], if there is one.
  String? copyOf(ChatFile file) => file is LocalFile
      ? copyAt(file.path) ?? _ofOriginals[(file.id, file.path)]
      : null;

  /// Whether [file] may be gone before it is sent. Anything but a path is an
  /// address the system hands out for a while.
  bool isPassing(ChatFile file) {
    if (file is! LocalFile || !p.isAbsolute(file.path)) return true;
    final path = p.normalize(file.path);
    return _passing.any((directory) => p.isWithin(directory, path));
  }

  /// Null in the place of the path stands for a file whose bytes are not on
  /// this phone.
  JsonMap encode(ChatFile file) {
    final path = file is LocalFile ? file.path : null;
    final copy = path == null ? null : copyAt(path);
    return withoutNulls({
      'id': file.id,
      'name': file.name,
      'type': file.mimeType,
      'size': file.size,
      'width': file.width,
      'height': file.height,
      'duration_ms': file.duration?.inMilliseconds,
      'path': copy == null ? path : null,
      'copy': copy,
    });
  }

  /// [copy] replaces the place that was written down, [size] the size. A file
  /// without a place gets an empty path, at which nothing can be read.
  LocalFile decode(JsonMap json, {String? copy, int? size}) {
    final kept = copy ?? json.text('copy');
    final milliseconds = json.integer('duration_ms');
    return LocalFile(
      id: json.str('id') ?? '',
      name: json.str('name') ?? '',
      mimeType: json.str('type') ?? 'application/octet-stream',
      path: kept == null ? json.str('path') ?? '' : pathOf(kept),
      size: size ?? json.integer('size') ?? 0,
      width: json.integer('width'),
      height: json.integer('height'),
      duration: milliseconds == null
          ? null
          : Duration(milliseconds: milliseconds),
      read: _read,
    );
  }

  /// Copies [file] to a name that begins with [stem]. [onCopied] is told that
  /// name while the copy still counts as used; whoever wants it says so there.
  /// Throws a [Trouble] if the file is gone or there is no room.
  Future<void> copy(
    ChatFile file, {
    required String stem,
    required void Function(String name) onCopied,
  }) async {
    final extension = p.extension(file.name);
    final name =
        '$stem${RegExp(r'^\.\w{1,10}$').hasMatch(extension) ? extension : ''}';
    final part = '$name.part';
    _inUse.addAll([name, part]);
    try {
      await _write(file, part, name);
      onCopied(name);
    } finally {
      _inUse.removeAll([name, part]);
    }
    await deleteUnused([name]);
  }

  Future<void> _write(ChatFile file, String part, String name) async {
    try {
      await Directory(directory).create(recursive: true);
      final copy = File(pathOf(part));
      final sink = await copy.open(mode: FileMode.writeOnly);
      try {
        await for (final piece in file.open()) {
          await sink.writeFrom(piece);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      await copy.rename(pathOf(name));
    } on FileSystemException catch (error) {
      throw troubleOf(error);
    }
  }

  /// Without the path, which can say more about the user than a log should.
  static Trouble troubleOf(FileSystemException error) => Trouble(
    error is PathNotFoundException || error is PathAccessException
        ? TroubleKind.notFound
        : TroubleKind.broken,
    detail: 'Cannot read or copy the file (${error.osError?.message})',
  );

  /// Remembers [copy] as that of [original], so that another one need not be
  /// made when it is sent.
  void remember(LocalFile original, String copy) =>
      _ofOriginals[(original.id, original.path)] = copy;

  /// The user has [copy] in hand. It stays until the next start.
  void handOut(String copy) => _inUse.add(copy);

  /// [isUsed] tells whether something on disk or about to be written there
  /// refers to a copy.
  void addOwner(bool Function(String copy) isUsed) => _owners.add(isUsed);

  bool _isOwned(String copy) => _owners.any((isUsed) => isUsed(copy));

  /// Deletes those of [copies] that no owner needs.
  Future<void> deleteUnused(Iterable<String> copies) async {
    for (final copy in copies.toList()) {
      if (!_isOwned(copy)) await _delete(copy);
    }
  }

  /// Deletes what nothing refers to: leftovers of a sudden end, and files that
  /// were handed back and never sent. Ends early when [isOver].
  Future<void> sweep({required bool Function() isOver}) async {
    final all = Directory(directory);
    try {
      if (!all.existsSync()) return;
      await for (final entry in all.list()) {
        if (isOver()) return;
        final name = p.basename(entry.path);
        if (_inUse.contains(name) || _ofOriginals.containsValue(name)) continue;
        if (!_isOwned(name)) await _delete(name);
      }
    } on FileSystemException catch (error) {
      _log.warning('Cannot tidy up (${error.osError?.errorCode})');
    }
  }

  Future<void> _delete(String copy) async {
    _inUse.remove(copy);
    _ofOriginals.removeWhere((_, name) => name == copy);
    try {
      await File(pathOf(copy)).delete();
    } on PathNotFoundException {
      // Gone already.
    } on FileSystemException catch (error) {
      _log.warning('Cannot delete a copy (${error.osError?.errorCode})');
    }
  }
}
