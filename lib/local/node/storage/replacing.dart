import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_daemon/fc_daemon.dart'
    show whatsAppDatabase, whatsAppKeyName;
import 'package:fc_runtime/fc_runtime.dart' show readMigrationReport;
import 'package:path/path.dart' as p;

import '../old_version.dart';
import '../phone_files.dart';
import '../remembered_secrets.dart';

/// Where the secrets of a backup wait for the next start.
const String waitingSecrets = 'restored_secrets';

/// What can only happen while no agent runs: putting a backup in the place of
/// the data, and deleting everything.
///
/// The app may be killed at any point. Whatever was begun is finished by the
/// next call of [finish].
final class Replacing {
  const Replacing({
    required this.files,
    required this.secrets,
    required this.oldVersion,
    this._forgetRest,
  });

  final PhoneFiles files;
  final RememberedSecrets secrets;

  final OldVersion oldVersion;

  /// Deletes what others keep of the agents: the Linux environment with their
  /// files, and all the app remembers.
  final Future<void> Function()? _forgetRest;

  /// Decides that everything is deleted. From here on there is no way back.
  Future<void> beginErasing() async {
    await File(files.erasing).create(recursive: true);
  }

  /// Deletes what version 1 has left behind, for a user who wants to keep what
  /// they use. The sign-ins of the browser stay when they cannot be taken over,
  /// and then this returns false.
  Future<bool> deleteOldVersion() async {
    if (!await _areSignInsTaken()) {
      // It can make the room that was missing.
      await _deleteAllButSignIns();
      if (!await _areSignInsTaken()) {
        await oldVersion.deleteSecrets(keepsSignIns: true);
        await _delete(files.withoutOld);
        return false;
      }
    }
    await _deleteOldVersion();
    return true;
  }

  Future<bool> _areSignInsTaken() async =>
      !Directory(oldVersion.signInsDirectory).existsSync() ||
      (await oldVersion.takeSignIns?.call() ?? true);

  Future<void> _deleteAllButSignIns() async {
    await for (final entity in Directory(
      oldVersion.directory,
    ).list(followLinks: false)) {
      if (!p.equals(entity.path, oldVersion.signInsDirectory)) {
        await _delete(entity.path);
      }
    }
    await _delete(oldVersion.whatsAppDirectory);
  }

  Future<void> _deleteOldVersion() async {
    await _delete(oldVersion.directory);
    await _delete(oldVersion.whatsAppDirectory);
    await oldVersion.deleteSecrets();
    await _delete(files.withoutOld);
  }

  /// From now on the agents start without the data of version 1, which stays
  /// where it is.
  Future<void> beginWithoutOldVersion() =>
      File(files.withoutOld).create(recursive: true);

  /// Whether there is data of version 1, moved in or not.
  bool get hasOldVersion => Directory(oldVersion.directory).existsSync();

  /// Whether there is data of version 1 that has not been moved in.
  bool get hasOldVersionWaiting =>
      File(files.withoutOld).existsSync() && hasOldVersion;

  Future<void> finish() async {
    if (File(files.erasing).existsSync()) await _erase();
    await _delete(files.incoming);
    await _delete(files.snapshot);
    await _delete(files.exports);
    for (final path in files.unfinishedMoves) {
      await _delete(path);
    }
    if (Directory(files.restored).existsSync()) await _bringIn();
    if (Directory(files.replaced).existsSync()) {
      if (Directory(files.home).existsSync()) {
        await _delete(files.replaced);
      } else {
        await Directory(files.replaced).rename(files.home);
      }
    }
    // It was moved in after all.
    if (hasOldVersionWaiting && readMigrationReport(files.home) != null) {
      await _delete(files.withoutOld);
    }
    if ((await secrets.names).contains(waitingSecrets)) {
      await secrets.delete(waitingSecrets);
    }
  }

  Future<void> _erase() async {
    for (final name in await secrets.names) {
      await secrets.delete(name);
    }
    await _deleteOldVersion();
    await _forgetRest?.call();
    for (final path in [
      files.restored,
      files.incoming,
      files.replaced,
      files.snapshot,
      files.exports,
      files.cache,
      files.home,
      ...files.unfinishedMoves,
      files.withoutOld,
      files.secretNames,
      // Last, because it says that something is left to do.
      files.erasing,
    ]) {
      await _delete(path);
    }
  }

  Future<void> _bringIn() async {
    await _takeSecrets();
    if (Directory(files.home).existsSync()) {
      // Who may connect belongs to this phone and not to a backup.
      for (final suffix in const ['', '-wal']) {
        final now = File(p.join(files.home, 'gateway.db$suffix'));
        if (now.existsSync()) {
          await now.copy(p.join(files.restored, 'gateway.db$suffix'));
        }
      }
      // So does the link of WhatsApp: its keys can only be used in one place.
      final link = Directory(p.dirname(whatsAppDatabase(files.home)));
      if (link.existsSync()) {
        await link.rename(p.dirname(whatsAppDatabase(files.restored)));
      }
      await _delete(files.replaced);
      await Directory(files.home).rename(files.replaced);
    }
    await Directory(files.restored).rename(files.home);
  }

  /// A backup without secrets leaves those of the phone: they fit the accounts
  /// if it was made here. The key of the store of WhatsApp stays in any case,
  /// with the store.
  Future<void> _takeSecrets() async {
    final waiting = tryDecodeJsonObject(await secrets.read(waitingSecrets));
    if (waiting == null) return;
    for (final MapEntry(key: name, :value) in waiting.entries) {
      if (value is String && name != whatsAppKeyName) {
        await secrets.write(name, value);
      }
    }
    for (final name in await secrets.names) {
      if (!waiting.containsKey(name) &&
          name != waitingSecrets &&
          name != whatsAppKeyName) {
        await secrets.delete(name);
      }
    }
  }

  /// Keeps [all] until the next start.
  Future<void> keepSecrets(Map<String, String>? all) => all == null
      ? secrets.delete(waitingSecrets)
      : secrets.write(waitingSecrets, jsonEncode(all));

  static Future<void> _delete(String path) async {
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return;
    await (type == FileSystemEntityType.directory
            ? Directory(path)
            : File(path))
        .delete(recursive: true);
  }
}
