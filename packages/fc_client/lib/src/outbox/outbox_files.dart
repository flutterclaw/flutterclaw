import 'dart:io';

import '../api/files.dart';
import '../store/kept_files.dart';
import 'parcel.dart';

/// Copies of files that the system may take away before they are sent.
final class OutboxFiles {
  const OutboxFiles(this._kept);

  final KeptFiles _kept;

  /// [file] as part of a new message.
  ParcelFile pack(ChatFile file) => ParcelFile(file, copy: _kept.copyOf(file));

  bool _needsCopy(ParcelFile packed) =>
      packed.copy == null && _kept.isPassing(packed.file);

  /// Makes the copies [parcel] needs, and tells [onCopied] the position of each.
  /// Throws a `Trouble` if a file is gone or there is no room.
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
      await _kept.copy(
        packed.file,
        stem: '${parcel.id}-$position',
        onCopied: (name) {
          if (parcel.isGone) return;
          packed.copy = name;
          onCopied(position);
        },
      );
      if (parcel.isGone) return;
    }
  }

  /// The file at [packed] as it is sent. Throws a `Trouble` if it is gone.
  Future<LocalFile> open(ParcelFile packed) async {
    final json = _kept.encode(packed.file);
    try {
      final path = _kept.decode(json, copy: packed.copy).path;
      final size = await File(path).length();
      return _kept.decode(json, copy: packed.copy, size: size);
    } on FileSystemException catch (error) {
      throw KeptFiles.troubleOf(error);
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
        _kept.handOut(copy);
        files.add(_kept.decode(_kept.encode(packed.file), copy: copy));
      }
    }
    return files;
  }

  /// Deletes the copies of messages that are gone.
  Future<void> discard(Iterable<Parcel> gone) => _kept.deleteUnused([
    for (final parcel in gone)
      for (final file in parcel.files) ?file.copy,
  ]);
}
