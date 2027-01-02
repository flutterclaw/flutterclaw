import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart'
    show isSoundDatabase, removeDeletedFrom, replaceDamagedCopy;
import 'package:path/path.dart' as p;

import '../../api/storage.dart';
import '../../this_phone.dart' show Trouble, TroubleKind;
import '../old_key.dart' show oldKeyName;
import '../phone_files.dart';
import 'byte_reader.dart';
import 'sealing.dart';
import 'tar.dart';
import 'trash.dart' show trashName;

// A backup is an archive with `backup.json`, which says what it is,
// `secrets.json` if it is encrypted, and the data below `home/`.

const int _format = 1;
const String _about = 'backup.json';
const String _secrets = 'secrets.json';

/// What a backup has of the data directory. Left out is who may connect, which
/// belongs to the phone, what can be downloaded again, and the trash. So is the
/// link of WhatsApp: a second phone, or an old copy, would use its keys twice.
const Set<String> _kept = {'config.json', 'agents', 'media'};
const String _database = 'state.db';

/// In a workspace, the copies of skills for commands. The next one that needs
/// them makes them again. See `SkillCopies` in `fc_runtime`.
const String _skillCopies = '.skills';

/// Earlier backups have it beside the database, with what was stored last.
const String _databaseLog = 'state.db-wal';

/// A database that was damaged when the backup was made, as the runtime calls
/// one that it has set aside.
final RegExp _damagedDatabase = RegExp(r'^state\.db\.damaged-\d{1,15}$');

/// The part of the progress that is over when the packing begins.
const double _prepared = 0.1;

/// Writes the backup. [PhoneFiles.snapshot] has a complete copy of the database.
/// A damaged one could not be restored. Then the backup has an empty one in its
/// place, which is what the runtime starts with after such damage, and the
/// damaged one beside it. What was deleted in a sound one is not in the backup.
///
/// The file gets its name when it is complete.
Future<void> Function(void Function(StorageProgress progress) tell)
writingBackup({
  required PhoneFiles files,
  required String target,
  required String version,
  required DateTime at,
  String? password,
  Map<String, String>? secrets,
}) => (tell) async {
  tell(const StorageProgress(0));
  final database = p.join(files.snapshot, _database);
  final damaged = isSoundDatabase(database)
      ? null
      : replaceDamagedCopy(database);
  tell(const StorageProgress(_prepared / 2));
  // Nobody can say which files the chats of a damaged one need.
  final media = damaged == null ? removeDeletedFrom(database) : null;
  tell(const StorageProgress(_prepared));
  final sources = [
    TarSource.file('home/$_database', database),
    ..._filesOf(files.home, media: media),
    // Last, so that no file of its chats is newer where it is unpacked.
    if (damaged != null) TarSource.file('home/${p.basename(damaged)}', damaged),
  ];
  final total = sources.fold(0, (sum, source) => sum + _sizeOf(source));
  final progress = _Progress(total, tell, from: _prepared);
  final archive = writeTar([
    TarSource.bytes(
      _about,
      _json({
        'format': _format,
        'app': version,
        'made_at': at.toUtc().toIso8601String(),
      }),
    ),
    if (secrets != null && password != null)
      TarSource.bytes(_secrets, _json(secrets)),
    ...sources,
  ], onBytes: progress.add);
  final packed = archive.transform(gzip.encoder);
  final partial = File('$target.part');
  final out = partial.openWrite();
  try {
    await out.addStream(
      password == null ? packed : seal(packed, password: password),
    );
  } finally {
    await out.close();
  }
  partial.renameSync(target);
  tell(StorageProgress(1, path: target, hasDamagedChats: damaged != null));
};

Uint8List _json(Object value) => utf8.encode(jsonEncode(value));

int _sizeOf(TarSource source) {
  final stat = File(source.path!).statSync();
  return stat.type == FileSystemEntityType.file ? stat.size : 0;
}

/// Links are left out: they could lead anywhere on the other phone. Of the files
/// of chats only those in [media] are taken, if that is known: the others belong
/// to chats that were deleted.
Iterable<TarSource> _filesOf(String home, {Set<String>? media}) sync* {
  Iterable<TarSource> visit(FileSystemEntity entry) sync* {
    final name = p.basename(entry.path);
    // What is half written.
    if (name == trashName || name == '.incoming') return;
    if (name == _skillCopies &&
        p.basename(p.dirname(entry.path)) == 'workspace') {
      return;
    }
    if (entry is Directory) {
      for (final child in entry.listSync(followLinks: false)) {
        yield* visit(child);
      }
    } else if (entry is File) {
      final path = p.split(p.relative(entry.path, from: home));
      if (media != null && path.first == 'media' && !media.contains(name)) {
        return;
      }
      yield TarSource.file(p.posix.joinAll(['home', ...path]), entry.path);
    }
  }

  for (final entry in Directory(home).listSync(followLinks: false)) {
    if (_kept.contains(p.basename(entry.path))) yield* visit(entry);
  }
}

/// Tells of every hundredth. The last one is for a file that is complete.
final class _Progress {
  _Progress(this._total, this._tell, {this._from = 0});

  final int _total;
  final void Function(StorageProgress progress) _tell;

  /// What was done before the first byte.
  final double _from;
  int _bytes = 0;
  int _hundredths = -1;

  void add(int bytes) {
    _bytes += bytes;
    final now = _total == 0 ? 0 : (_bytes * 100 ~/ _total).clamp(0, 99);
    if (now <= _hundredths) return;
    _hundredths = now;
    _tell(StorageProgress(_from + now / 100 * (1 - _from)));
  }
}

/// A step of [unpackingBackup].
sealed class Unpacking {
  const Unpacking();
}

final class UnpackingGoesOn extends Unpacking {
  const UnpackingGoesOn(this.done);

  final double done;
}

/// Everything is in [PhoneFiles.incoming].
final class Unpacked extends Unpacking {
  const Unpacked(this.secrets);

  /// Null when the backup has none.
  final Map<String, String>? secrets;
}

/// Checks the backup at [path] and unpacks it into [PhoneFiles.incoming].
Future<void> Function(void Function(Unpacking step) tell) unpackingBackup({
  required PhoneFiles files,
  required String path,
  required String version,
  String? password,
}) => (tell) async {
  final length = File(path).lengthSync();
  final progress = _Progress(
    length,
    (step) => tell(UnpackingGoesOn(step.done)),
  );
  final incoming = Directory(files.incoming);
  if (incoming.existsSync()) incoming.deleteSync(recursive: true);
  incoming.createSync(recursive: true);
  try {
    final unpacked = await _unpack(
      ByteReader(await _contentOf(path, password, progress.add)),
      incoming.path,
      version,
    );
    tell(unpacked);
  } on Object catch (error, stack) {
    incoming.deleteSync(recursive: true);
    Error.throwWithStackTrace(_explained(error), stack);
  }
};

Object _explained(Object error) => switch (error) {
  WrongPassword() => Trouble(
    TroubleKind.rejected,
    detail: 'The password does not open this backup.',
    reason: BackupLock.passwordWrong.name,
  ),
  NewerSeal() => _tooNew,
  // Dart reports broken gzip data as one of these.
  FormatException() ||
  FileSystemException(osError: null) ||
  ArgumentError() => const Trouble(
    TroubleKind.broken,
    detail: 'The file is damaged or is not a backup of FlutterClaw.',
  ),
  _ => error,
};

const Trouble _tooNew = Trouble(
  TroubleKind.appTooOld,
  detail: 'A newer version of the app has made this backup.',
);

/// Whether the backup at [path] is encrypted.
Future<bool> isLockedBackup(String path) async =>
    isSealed(await ByteReader(File(path).openRead(0, 8)).takeUpTo(8));

/// The archive, decrypted if need be and still packed.
Future<Stream<List<int>>> _contentOf(
  String path,
  String? password,
  void Function(int bytes) onBytes,
) async {
  final bytes = File(path).openRead().map((chunk) {
    onBytes(chunk.length);
    return chunk;
  });
  if (!await isLockedBackup(path)) {
    return bytes.transform(gzip.decoder);
  }
  if (password == null || password.isEmpty) {
    throw Trouble(
      TroubleKind.rejected,
      detail: 'This backup needs its password.',
      reason: BackupLock.passwordMissing.name,
    );
  }
  return unseal(ByteReader(bytes), password: password).transform(gzip.decoder);
}

Future<Unpacked> _unpack(ByteReader input, String into, String version) async {
  var isKnown = false;
  Map<String, String>? secrets;
  try {
    await for (final entry in readTar(input)) {
      if (!isKnown) {
        // It comes first, before anything is written.
        if (entry.name != _about) throw const FormatException('Not a backup');
        _checkAbout(await _small(entry), version);
        isKnown = true;
      } else if (entry.name == _secrets) {
        final all = _object(await _small(entry));
        secrets = {
          for (final MapEntry(:key, :value) in all.entries)
            // The start would make an access key of it, and who may connect
            // belongs to the phone. No backup of ours has it.
            if (value is String && key != oldKeyName) key: value,
        };
      } else if (_placeOf(entry.name) case final place?) {
        await _write(entry, p.join(into, place));
      } else {
        await entry.chunks.drain<void>();
      }
    }
  } finally {
    await input.close();
  }
  final database = p.join(into, _database);
  if (!isKnown || !File(database).existsSync()) {
    throw const FormatException('Something is missing');
  }
  // It may have been damaged already when the backup was made.
  if (!isSoundDatabase(database)) throw const FormatException('Damaged');
  return Unpacked(secrets);
}

/// Path below the data directory. Null for what does not belong there, such as
/// a list of who may connect that somebody has added.
String? _placeOf(String name) {
  final parts = p.posix.split(name);
  if (parts.length < 2 || parts.first != 'home') return null;
  final isPlain = parts.every(
    (part) => part != '.' && part != '..' && part.isNotEmpty,
  );
  if (!isPlain || name.contains('\u0000') || p.posix.isAbsolute(name)) {
    throw const FormatException('A name leads outside');
  }
  final top = parts[1];
  final isOurs = parts.length == 2
      ? top == _database ||
            top == _databaseLog ||
            top == 'config.json' ||
            _damagedDatabase.hasMatch(top)
      : _kept.contains(top) && top != 'config.json';
  return isOurs ? p.joinAll(parts.skip(1)) : null;
}

/// On disk when it completes: the directory gets its final name later, and that
/// must not survive a sudden end while its files do not.
Future<void> _write(TarEntry entry, String path) async {
  await Directory(p.dirname(path)).create(recursive: true);
  final file = await File(path).open(mode: FileMode.writeOnly);
  try {
    await for (final chunk in entry.chunks) {
      await file.writeFrom(chunk);
    }
    await file.flush();
  } finally {
    await file.close();
  }
}

Future<Uint8List> _small(TarEntry entry) async {
  if (entry.length > 8 << 20) throw const FormatException('It is too long');
  final bytes = BytesBuilder();
  await entry.chunks.forEach(bytes.add);
  return bytes.takeBytes();
}

JsonMap _object(Uint8List bytes) =>
    tryDecodeJsonObject(utf8.decode(bytes)) ??
    (throw const FormatException('Not JSON'));

/// An older app cannot read the database of a newer one.
void _checkAbout(Uint8List bytes, String version) {
  final about = _object(bytes);
  if (about.requireInt('format') > _format ||
      _isNewer(about.str('app') ?? '', version)) {
    throw _tooNew;
  }
}

bool _isNewer(String a, String b) {
  List<int> numbers(String version) => [
    for (final part in version.split(RegExp('[+-]')).first.split('.'))
      int.tryParse(part) ?? 0,
  ];
  final (left, right) = (numbers(a), numbers(b));
  for (var i = 0; i < left.length; i++) {
    final other = i < right.length ? right[i] : 0;
    if (left[i] != other) return left[i] > other;
  }
  return false;
}
