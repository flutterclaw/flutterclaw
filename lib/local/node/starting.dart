import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_llm/fc_llm.dart' show LlmBackendFactory;
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../this_phone.dart' show PhoneMovingIn, PhoneReady, PhoneState;
import 'node_phone.dart' show PhoneStart;
import 'old_key.dart';
import 'old_version.dart';
import 'phone_files.dart';
import 'remembered_secrets.dart';
import 'storage/replacing.dart';

/// Everything that happens before the agent works: finishing what the last run
/// left undone, taking over the data of version 1, and starting the isolate.
final class Starting {
  const Starting({
    required this.files,
    required this.version,
    required this.host,
    required this.replacing,
    this._readFreeSpace,
    this._llm,
  });

  final PhoneFiles files;

  /// Version of the app.
  final String version;
  final HostServices host;

  /// Also knows what version 1 has left behind.
  final Replacing replacing;

  /// Bytes that are free for the agents. Null when the system does not tell.
  final Future<int?> Function()? _readFreeSpace;

  /// For tests. A top-level function.
  final LlmBackendFactory? _llm;

  PhoneStart get call => _start;

  Future<NodeIsolate> _start(void Function(PhoneState state) tell) async {
    await replacing.finish();
    await _moveIn((done) => tell(PhoneMovingIn(done)));
    await takeOverOldKey(home: files.home, secrets: replacing.secrets);
    final node = await NodeIsolate.start(
      NodeOptions(
        home: files.home,
        version: version,
        cacheDirectory: files.cache,
      ),
      host: HostWithSecrets(host, secrets: replacing.secrets),
      llm: _llm,
    );
    // Not from the migration itself: the app may have been closed since then.
    tell(PhoneReady(movedIn: await _reportIn(files.home)));
    return node;
  }

  static Future<MigrationReport?> _reportIn(String home) async =>
      readMigrationReport(home);

  /// Runs in an isolate of its own, because it reads and writes everything the
  /// user ever had. The keychain stays here, where the plugins are.
  Future<void> _moveIn(void Function(double done) onProgress) async {
    final OldVersion(directory: oldVersion, :readSecret) = replacing.oldVersion;
    // Looked at here first, so that a new phone neither starts an isolate nor
    // shows that something moves.
    if (!Directory(oldVersion).existsSync()) return;
    final home = Directory(files.home);
    if (home.existsSync() && !await home.list().isEmpty) return;
    final keychains = RemoteServer(
      _Keychains(replacing.secrets, readSecret, _readFreeSpace),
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
          oldVersion,
          files.home,
          keychains.port,
          progress.sendPort,
          knowsFreeSpace: _readFreeSpace != null,
        ),
        debugName: 'moving in',
      );
    } finally {
      await updates.cancel();
      progress.close();
      await keychains.close();
    }
  }

  static Future<void> Function() _migration(
    String oldVersion,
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

  static Level _levelOf(int value) => Level.LEVELS.lastWhere(
    (level) => level.value <= value,
    orElse: () => Level.INFO,
  );

  static Future<String?> _readOld(Remote<_Keychains> phone, String key) =>
      phone.run((keychains) => keychains.readOld(key));

  static Future<int?> _freeSpace(Remote<_Keychains> phone) =>
      phone.run((keychains) => keychains.readFreeSpace?.call());
}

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
