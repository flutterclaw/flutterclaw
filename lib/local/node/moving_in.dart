import 'dart:async';
import 'dart:isolate';

import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import 'old_version.dart';

/// Builds the data directory [home] from what version 1 has left, which stays as
/// it is. Throws a [MigrationPostponed] when that is not possible now.
Future<void> moveIn(
  OldVersion old, {
  required String home,
  required SecretStore secrets,
  required void Function(double done) onProgress,
}) => _apart(
  old,
  secrets,
  _whole(
    old.directory,
    old.whatsAppDirectory,
    home,
    knowsFreeSpace: old.readFreeSpace != null,
  ),
  onProgress: onProgress,
);

/// Adds to the data directory [home], which 2.0.0 made of version 1, what that
/// one had to leave behind. Throws like [moveIn], and then [home] can be used as
/// it is.
Future<void> moveRest(
  OldVersion old, {
  required String home,
  required SecretStore secrets,
}) => _apart(old, secrets, _rest(old.directory, old.whatsAppDirectory, home));

/// Reads and writes much. [progress] takes what has been done, from 0 to 1.
typedef _Work = Future<void> Function(
  Remote<_Keychains> phone,
  SendPort progress,
);

/// Runs [work] in an isolate of its own, because it has to do with everything
/// the user ever had. The keychain stays here, where the plugins are.
Future<void> _apart(
  OldVersion old,
  SecretStore secrets,
  _Work work, {
  void Function(double done)? onProgress,
}) async {
  final keychains = RemoteServer(
    _Keychains(secrets, old.readSecret, old.readFreeSpace),
  );
  final progress = ReceivePort('app.moving');
  final updates = progress.listen((news) {
    switch (news) {
      case final double done:
        onProgress?.call(done);
      case (final String logger, final int level, final String text):
        Logger(logger).log(_levelOf(level), text);
    }
  });
  try {
    await Isolate.run(
      _withLog(keychains.port, progress.sendPort, work),
      debugName: 'moving in',
    );
  } finally {
    await updates.cancel();
    progress.close();
    await keychains.close();
  }
}

Future<void> Function() _withLog(
  SendPort keychains,
  SendPort progress,
  _Work work,
) => () async {
  final phone = Remote<_Keychains>(keychains);
  // An isolate has a log of its own, which nobody would see.
  final records = Logger.root.onRecord.listen(
    (record) => progress.send((
      record.loggerName,
      record.level.value,
      [
        record.message,
        if (record.error case final error?) '${error.runtimeType}',
        if (record.stackTrace case final trace?) '$trace',
      ].join('\n'),
    )),
  );
  try {
    await work(phone, progress);
  } finally {
    await records.cancel();
    phone.close();
  }
};

// Only what an isolate can be given is in these two.

_Work _whole(
  String oldVersion,
  String whatsApp,
  String home, {
  required bool knowsFreeSpace,
}) =>
    (phone, progress) => migrateFromVersion1(
      from: _source(phone, oldVersion, whatsApp),
      home: home,
      secrets: _RemoteSecrets(phone),
      onProgress: (now) => progress.send(now.fraction),
      readFreeSpace: knowsFreeSpace ? () => _freeSpace(phone) : null,
    );

_Work _rest(String oldVersion, String whatsApp, String home) =>
    (phone, _) => moveRestIn(
      from: _source(phone, oldVersion, whatsApp),
      home: home,
      secrets: _RemoteSecrets(phone),
    );

LegacySource _source(
  Remote<_Keychains> phone,
  String oldVersion,
  String whatsApp,
) => LegacySource(
  directory: oldVersion,
  readSecret: (key) => _readOld(phone, key),
  whatsAppDirectory: whatsApp,
);

Level _levelOf(int value) => Level.LEVELS.lastWhere(
  (level) => level.value <= value,
  orElse: () => Level.INFO,
);

Future<String?> _readOld(Remote<_Keychains> phone, String key) =>
    phone.run((keychains) => keychains.readOld(key));

Future<int?> _freeSpace(Remote<_Keychains> phone) =>
    phone.run((keychains) => keychains.readFreeSpace?.call());

/// What the migration needs from the isolate of the app.
final class _Keychains {
  const _Keychains(this.secrets, this.readOld, this.readFreeSpace);

  final SecretStore secrets;
  final Future<String?> Function(String key) readOld;
  final Future<int?> Function()? readFreeSpace;
}

final class _RemoteSecrets implements SecretStore {
  const _RemoteSecrets(this._phone);

  final Remote<_Keychains> _phone;

  @override
  Future<String?> read(String name) =>
      _phone.run((keychains) => keychains.secrets.read(name));

  @override
  Future<void> write(String name, String value) =>
      _phone.run((keychains) => keychains.secrets.write(name, value));

  @override
  Future<void> delete(String name) =>
      _phone.run((keychains) => keychains.secrets.delete(name));
}
