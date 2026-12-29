import 'dart:async';
import 'dart:isolate';

import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import 'old_version.dart';

/// Builds the data directory [home] from what version 1 has left, which stays as
/// it is. Throws a [MigrationPostponed] when that is not possible now.
///
/// Runs in an isolate of its own, because it reads and writes everything the
/// user ever had. The keychain stays here, where the plugins are.
Future<void> moveIn(
  OldVersion old, {
  required String home,
  required SecretStore secrets,
  required void Function(double done) onProgress,
}) async {
  final keychains = RemoteServer(
    _Keychains(secrets, old.readSecret, old.readFreeSpace),
  );
  final progress = ReceivePort('app.moving');
  final updates = progress.listen((news) {
    switch (news) {
      case final double done:
        onProgress(done);
      case (final String logger, final int level, final String text):
        Logger(logger).log(_levelOf(level), text);
    }
  });
  try {
    await Isolate.run(
      _migration(
        old.directory,
        old.whatsAppDirectory,
        home,
        keychains.port,
        progress.sendPort,
        knowsFreeSpace: old.readFreeSpace != null,
      ),
      debugName: 'moving in',
    );
  } finally {
    await updates.cancel();
    progress.close();
    await keychains.close();
  }
}

Future<void> Function() _migration(
  String oldVersion,
  String whatsApp,
  String home,
  SendPort keychains,
  SendPort progress, {
  required bool knowsFreeSpace,
}) => () async {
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
    await migrateFromVersion1(
      from: LegacySource(
        directory: oldVersion,
        readSecret: (key) => _readOld(phone, key),
        whatsAppDirectory: whatsApp,
      ),
      home: home,
      secrets: _RemoteSecrets(phone),
      onProgress: (now) => progress.send(now.fraction),
      readFreeSpace: knowsFreeSpace ? () => _freeSpace(phone) : null,
    );
  } finally {
    await records.cancel();
    phone.close();
  }
};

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
