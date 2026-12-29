import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:fc_client/fc_client.dart' show KeyStore;
import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../../host/secrets/phone_secrets.dart' show SecretsUnavailable;
import '../error_kind.dart';
import 'old_sign_ins.dart';
import 'sign_in_seal.dart';

final Logger _log = Logger('app.device.sign_ins');

/// [SignInShelf] in files of the app: one for each name, encrypted with a key
/// in the keychain.
///
/// No backup takes them along, neither that of the system nor that of the app.
/// The key is not among the secrets the app remembers the names of, because
/// those are part of its backup.
final class KeptSignIns implements SignInShelf {
  KeptSignIns({
    required this._directory,
    required this._keys,
    required this._old,
    this._clock = const SystemClock(),
  });

  /// The rules of the systems for backups name it too.
  static const String folder = 'sign_ins';
  static const String keyName = 'browser_sign_ins_key';
  static const String _ending = '.signin';

  /// More than any file of [SignInShelf.mostBytes] has.
  static const int _mostOfFile = SignInShelf.mostBytes + (1 << 20);

  final Directory _directory;
  final KeyStore _keys;
  final OldSignIns _old;
  final Clock _clock;
  final Mutex _mutex = Mutex();
  bool _isSettled = false;

  /// Takes over what version 1 has saved, if that is still to be done. Whoever
  /// uses the sign-ins waits for it; nobody else has to. Returns whether nothing
  /// is left there that is worth keeping. Otherwise the next use tries again.
  Future<bool> settle() async {
    try {
      return await _using(() async => _isSettled);
    } on PhoneFailed {
      return false;
    }
  }

  Future<T> _using<T>(Future<T> Function() work) => _mutex.run(() async {
    try {
      if (!_isSettled) _isSettled = await _bringOver();
      return await work();
    } on SecretsUnavailable {
      throw const PhoneFailed(
        'The phone does not give out its keys right now, so the saved sign-ins '
        'cannot be used. Try again when it is unlocked.',
      );
    } on FileSystemException catch (error) {
      _log.warning('Saved sign-ins: ${kindOf(error)}');
      throw const PhoneFailed(
        'The files of the saved sign-ins could not be used. The storage of the '
        'phone may be full.',
      );
    }
  });

  Future<bool> _bringOver() async {
    try {
      await _deleteUnfinished();
      return await _old.bringOver(
        has: (name) => _fileOf(name).existsSync(),
        save: _write,
      );
    } on FileSystemException catch (error) {
      // What is here can be used all the same, and deleted to make room.
      _log.warning('Profiles of version 1 are left: ${kindOf(error)}');
      return false;
    }
  }

  @override
  Future<List<SavedSignIns>> all() => _using(() async {
    final names = _names();
    if (names.isEmpty) return const [];
    final key = await _key();
    return [for (final name in names) await _look(name, key)];
  });

  List<String> _names() => [
    if (_directory.existsSync())
      for (final entity in _directory.listSync())
        if (entity is File && entity.path.endsWith(_ending))
          if (p.basenameWithoutExtension(entity.path) case final name
              when SignInShelf.isName(name))
            name,
  ]..sort();

  Future<SavedSignIns> _look(String name, List<int>? key) async {
    final file = _fileOf(name);
    try {
      if (key == null) throw const FormatException('No key');
      final head = await openHead(key, await _startOf(file), name: name);
      return SavedSignIns(
        name,
        savedAt: DateTime.fromMillisecondsSinceEpoch(
          head.requireInt('saved_at'),
          isUtc: true,
        ),
        sites: head.strings('sites'),
      );
    } on FileSystemException {
      rethrow;
    } on Exception catch (error) {
      _log.info('Sign-ins cannot be read any more: ${kindOf(error)}');
      return SavedSignIns(
        name,
        savedAt: file.lastModifiedSync(),
        isReadable: false,
      );
    }
  }

  static Future<Uint8List> _startOf(File file) async {
    final open = await file.open();
    try {
      final start = await open.read(startLength);
      final end = headEnd(start);
      if (end > await open.length()) throw const FormatException('Too short');
      return Uint8List.fromList([
        ...start,
        ...await open.read(end - start.length),
      ]);
    } finally {
      await open.close();
    }
  }

  @override
  Future<void> save(String name, SignIns signIns) => _using(() async {
    if (!_fileOf(name).existsSync() &&
        _names().length >= SignInShelf.mostNames) {
      throw const PhoneFailed(
        'Nothing was saved: there are ${SignInShelf.mostNames} saved sign-ins '
        'already. Delete one that is not needed.',
      );
    }
    if (!await _write(name, signIns, _clock.now())) {
      throw const PhoneFailed(
        'Nothing was saved: these sites keep more than '
        '${SignInShelf.mostBytes >> 20} MB. Close the pages that do not matter '
        'and try again.',
      );
    }
  });

  /// False when it is too much.
  Future<bool> _write(String name, SignIns signIns, DateTime savedAt) async {
    final key = await _key() ?? await _makeKey();
    final bytes = await _sealed(key, name, signIns, savedAt);
    if (bytes == null) return false;
    await _directory.create(recursive: true);
    // The one before stays until the new one is complete.
    final next = File('${_fileOf(name).path}$_unfinished');
    await next.writeAsBytes(bytes, flush: true);
    await next.rename(_fileOf(name).path);
    return true;
  }

  /// Megabytes of JSON would stop the pages of the app, so this and [_opened]
  /// are done elsewhere.
  static Future<Uint8List?> _sealed(
    List<int> key,
    String name,
    SignIns signIns,
    DateTime savedAt,
  ) => Isolate.run(() async {
    final body = utf8.encode(jsonEncode(signIns.toJson()));
    if (body.length > SignInShelf.mostBytes) return null;
    return sealSignIns(
      key,
      name: name,
      head: {
        'saved_at': savedAt.millisecondsSinceEpoch,
        'sites': [for (final site in signIns.sites) site.host],
      },
      body: body,
    );
  });

  @override
  Future<SignIns?> read(String name) => _using(() async {
    final file = _fileOf(name);
    if (!file.existsSync()) return null;
    try {
      final key = await _key();
      if (key == null || await file.length() > _mostOfFile) {
        throw const FormatException('No key');
      }
      return await _opened(key, name, await file.readAsBytes());
    } on SecretsUnavailable {
      rethrow;
    } on FileSystemException {
      rethrow;
    } on Exception catch (error) {
      _log.warning('Sign-ins cannot be read any more: ${kindOf(error)}');
      throw PhoneFailed(
        '"$name" cannot be read any more, as after the phone was restored. It '
        'can only be deleted. The user has to sign in again.',
      );
    }
  });

  static Future<SignIns> _opened(List<int> key, String name, Uint8List bytes) =>
      Isolate.run(
        () async => SignIns.fromJson(await openBody(key, bytes, name: name)),
      );

  @override
  Future<bool> delete(String name) => _using(() async {
    final file = _fileOf(name);
    final wasLeft = !_isSettled && await _old.delete(name);
    if (!file.existsSync()) return wasLeft;
    await file.delete();
    return true;
  });

  /// Deletes all of them, also those of version 1, and the keys. Goes on when
  /// something fails, and throws after that when files are left.
  Future<void> forget() => _mutex.run(() async {
    var isDone = true;
    // Without their keys nobody can read what may be left.
    for (final name in [keyName, OldSignIns.keyName]) {
      try {
        await _keys.delete(name);
      } on SecretsUnavailable catch (error) {
        _log.warning('A key was not deleted: ${kindOf(error)}');
      }
    }
    for (final directory in [_directory, _old.directory]) {
      try {
        if (directory.existsSync()) await directory.delete(recursive: true);
      } on FileSystemException catch (error) {
        _log.severe('Saved sign-ins were not deleted: ${kindOf(error)}');
        isDone = false;
      }
    }
    if (!isDone) {
      throw const PhoneFailed('Some of the saved sign-ins are still there.');
    }
  });

  static const String _unfinished = '.new';

  File _fileOf(String name) => SignInShelf.isName(name)
      ? File(p.join(_directory.path, '$name$_ending'))
      : throw const PhoneFailed('This is not a name for sign-ins.');

  Future<void> _deleteUnfinished() async {
    if (!_directory.existsSync()) return;
    for (final entity in _directory.listSync()) {
      if (entity.path.endsWith(_unfinished)) await entity.delete();
    }
  }

  /// Null when there is none, or when the phone has lost it.
  Future<List<int>?> _key() async {
    final text = await _keys.read(keyName);
    try {
      final key = base64Decode(text ?? '');
      return key.length == 32 ? key : null;
    } on FormatException {
      return null;
    }
  }

  Future<List<int>> _makeKey() async {
    final key = newSealKey();
    await _keys.write(keyName, base64Encode(key));
    return key;
  }
}
