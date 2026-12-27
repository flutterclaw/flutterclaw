import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../api/files.dart';
import '../api/trouble.dart';
import '../store/kept_files.dart';
import 'parcel.dart';

final Logger _log = Logger('fc.client.outbox');

/// Copies of files that the system may take away before they are sent.
final class OutboxFiles {
  /// [passing] are the directories whose content does not last: those for
  /// temporary files, caches and what pickers return.
  OutboxFiles(this._kept, {required Iterable<String> passing})
    : _passing = {
        for (final directory in passing) ...[
          p.normalize(directory),
          ?_resolve(directory),
        ],
      };

  final KeptFiles _kept;
  final Set<String> _passing;

  /// Copies that are being written, or were handed back to the user, who may
  /// send them again.
  final Set<String> _inUse = {};

  /// A directory can have two names, as `/var` and `/private/var` on iOS.
  static String? _resolve(String directory) {
    try {
      return Directory(directory).resolveSymbolicLinksSync();
    } on FileSystemException {
      return null;
    }
  }

  /// [file] as part of a new message.
  ParcelFile pack(ChatFile file) => ParcelFile(
    file,
    copy: file is LocalFile ? _kept.copyAt(file.path) : null,
  );

  bool _needsCopy(ParcelFile packed) {
    if (packed.copy != null) return false;
    final file = packed.file;
    // Anything but a path is an address the system hands out for a while.
    if (file is! LocalFile || !p.isAbsolute(file.path)) return true;
    final path = p.normalize(file.path);
    return _passing.any((directory) => p.isWithin(directory, path));
  }

  /// Makes the copies [parcel] needs, and tells [onCopied] the position of each.
  /// Throws a [Trouble] if a file is gone or there is no room.
  Future<void> keep(Parcel parcel, void Function(int position) onCopied) {
    if (!parcel.files.any(_needsCopy)) return Future.value();
    return parcel.keeping ??= _keep(
      parcel,
      onCopied,
    ).whenComplete(() => parcel.keeping = null);
  }

  Future<void> _keep(Parcel parcel, void Function(int) onCopied) async {
    for (final (position, packed) in parcel.files.indexed) {
      if (!_needsCopy(packed)) continue;
      final extension = p.extension(packed.file.name);
      final name =
          '${parcel.id}-$position'
          '${RegExp(r'^\.\w{1,10}$').hasMatch(extension) ? extension : ''}';
      final part = '$name.part';
      _inUse.addAll([name, part]);
      try {
        await _copy(packed.file, part, name);
        if (parcel.isGone) return await _delete(name);
        packed.copy = name;
        onCopied(position);
      } finally {
        _inUse.removeAll([name, part]);
      }
    }
  }

  Future<void> _copy(ChatFile file, String part, String name) async {
    try {
      await Directory(_kept.directory).create(recursive: true);
      final copy = File(_kept.pathOf(part));
      final sink = await copy.open(mode: FileMode.writeOnly);
      try {
        await for (final piece in file.open()) {
          await sink.writeFrom(piece);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      await copy.rename(_kept.pathOf(name));
    } on FileSystemException catch (error) {
      throw _troubleOf(error);
    }
  }

  /// Without the path, which can say more about the user than a log should.
  static Trouble _troubleOf(FileSystemException error) => Trouble(
    error is PathNotFoundException || error is PathAccessException
        ? TroubleKind.notFound
        : TroubleKind.broken,
    detail: 'Cannot read or copy the file (${error.osError?.message})',
  );

  /// The file at [packed] as it is sent. Throws a [Trouble] if it is gone.
  Future<LocalFile> open(ParcelFile packed) async {
    final json = _kept.encode(packed.file);
    try {
      final path = _kept.decode(json, copy: packed.copy).path;
      final size = await File(path).length();
      return _kept.decode(json, copy: packed.copy, size: size);
    } on FileSystemException catch (error) {
      throw _troubleOf(error);
    }
  }

  /// The files of [parcel] for the user, who may send them again.
  List<ChatFile> handBack(Parcel parcel) {
    final files = <ChatFile>[];
    for (final packed in parcel.files) {
      final copy = packed.copy;
      if (copy == null) {
        files.add(packed.file);
      } else {
        _inUse.add(copy);
        files.add(_kept.decode(_kept.encode(packed.file), copy: copy));
      }
    }
    return files;
  }

  /// Deletes the copies of messages that are gone.
  Future<void> discard(Iterable<Parcel> gone, Iterable<Parcel> left) async {
    final used = {
      for (final parcel in left)
        for (final file in parcel.files) file.copy,
    };
    for (final parcel in gone) {
      for (final file in parcel.files) {
        final copy = file.copy;
        if (copy != null && !used.contains(copy)) await _delete(copy);
      }
    }
  }

  /// Deletes what nothing refers to: leftovers of a sudden end, and files that
  /// were handed back and never sent. [isUsed] is asked right before.
  Future<void> sweep(bool Function(String copy) isUsed) async {
    final directory = Directory(_kept.directory);
    try {
      if (!directory.existsSync()) return;
      await for (final entry in directory.list()) {
        final name = p.basename(entry.path);
        if (!_inUse.contains(name) && !isUsed(name)) await _delete(name);
      }
    } on FileSystemException catch (error) {
      _log.warning('Cannot tidy up (${error.osError?.errorCode})');
    }
  }

  Future<void> _delete(String copy) async {
    _inUse.remove(copy);
    try {
      await File(_kept.pathOf(copy)).delete();
    } on PathNotFoundException {
      // Gone already.
    } on FileSystemException catch (error) {
      _log.warning('Cannot delete a copy (${error.osError?.errorCode})');
    }
  }
}
