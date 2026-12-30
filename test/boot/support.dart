import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_client/fc_client.dart' show LiveValue;
import 'package:fc_core/fc_core.dart' show Clock, SystemClock;
import 'package:fc_daemon/fc_daemon.dart' show WhatsAppFactory, linkedWhatsApp;
import 'package:fc_llm/fc_llm.dart' show LlmBackendFactory;
import 'package:fc_native/fc_native.dart' show NativeStatus;
import 'package:fc_native/testing.dart' show FakeNative;
import 'package:fc_phone/testing.dart' show FakePhone;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/log_book.dart';
import 'package:flutterclaw/boot/app_paths.dart';
import 'package:flutterclaw/boot/core/app_core.dart';
import 'package:flutterclaw/boot/core/phone_parts.dart';
import 'package:flutterclaw/boot/core/surroundings.dart';
import 'package:flutterclaw/boot/running_app.dart';
import 'package:flutterclaw/device/camera/temp_files.dart';
import 'package:flutterclaw/device/web/kept_sign_ins.dart';
import 'package:flutterclaw/device/web/old_sign_ins.dart';
import 'package:flutterclaw/host/secrets/phone_secrets.dart';
import 'package:flutterclaw/host/secrets/secret_vault.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../support/fake_calls.dart';
import '../support/fake_services.dart'
    show FakeOutside, FakeOwnRecognition, FakeRecordings, FakeSpeech;

/// The keychain of a phone, which stays when the app is gone.
final class MemoryVault implements SecretVault {
  final Map<String, String> values = {};

  /// As before the phone was unlocked for the first time.
  bool isLocked = false;

  /// Nothing is read before it completes.
  Future<void>? delay;

  @override
  Future<String?> read(String key) async {
    if (delay case final delay?) await delay;
    if (isLocked) throw const VaultException(VaultFault.unavailable, 'locked');
    return values[key];
  }

  @override
  Future<void> write(
    String key,
    String value, {
    bool startsOver = false,
  }) async => values[key] = value;

  @override
  Future<void> delete(String key, {bool startsOver = false}) async =>
      values.remove(key);
}

/// A phone with this app on it. The app is the real one; around it is what a
/// phone would do.
final class AppPhone {
  AppPhone({
    this.isAndroid = true,
    this.llm,
    this.whatsApp = linkedWhatsApp,
    this.clock = const SystemClock(),
  }) {
    addTearDown(close);
  }

  final bool isAndroid;
  final LlmBackendFactory? llm;

  /// Another one for each process, as far as a test needs it.
  WhatsAppFactory whatsApp;
  final Clock clock;
  final Directory root = Directory.systemTemp.createTempSync('boot_');
  final vault = MemoryVault();
  final speech = FakeSpeech();
  final line = FakeCallLine();
  final recordings = FakeRecordings();
  final outside = FakeOutside();
  final isInTalk = LiveValue(false);

  late final FakePhone phone = FakePhone(
    isAndroid: isAndroid,
    time: const SystemClock(),
  );

  /// Settings of the agents, for a new directory.
  Map<String, Object?> config = const {};

  /// Where the gateway of a new directory listens.
  int hermesPort = 0;
  int openClawPort = 0;

  late final paths = AppPaths(
    support: '${root.path}/support',
    documents: '${root.path}/documents',
    cache: '${root.path}/cache',
    temporary: '${root.path}/temporary',
  );

  /// Another one for each process: what the system has given out is gone with it.
  FakeNative native = FakeNative();
  RunningApp? app;
  Widget? window;
  int windows = 0;
  int deletedOldSecrets = 0;

  AppCore get core => app!.core!;

  /// What the system has written about the app to its own files.
  Future<RunningApp> open({bool waitsForAgents = true}) async {
    await _writeConfig();
    final app = this.app = RunningApp(
      Surroundings(
        native: native.native,
        paths: paths,
        isAndroid: isAndroid,
        clock: clock,
        secrets: PhoneSecrets(vault, pause: (_) async {}),
        deleteOldSecrets: ({keepsSignIns = false}) async {
          deletedOldSecrets++;
          if (!keepsSignIns) vault.values.remove(OldSignIns.keyName);
        },
        makePhone: _makePhone,
        llm: llm,
        whatsApp: whatsApp,
      ),
      log: LogBook(),
      show: (widget) {
        window = widget;
        windows++;
      },
    );
    await app.start();
    if (app.core == null) return app;
    if (waitsForAgents) await until(core.phone.state, (s) => s is PhoneReady);
    return app;
  }

  /// Those a phone would have in place of the ones of [phone].
  KeptSignIns get signIns =>
      keptSignIns(paths, PhoneSecrets(vault, pause: (_) async {}), clock);

  /// Thrown once, when the app puts its parts together, after [beforeObstacle].
  Exception? obstacle;
  void Function()? beforeObstacle;

  /// What the app has told its phone.
  late PhoneSetting setting;

  Future<PhoneParts> _makePhone(PhoneSetting setting) async {
    this.setting = setting;
    if (obstacle case final obstacle?) {
      this.obstacle = null;
      beforeObstacle?.call();
      throw obstacle;
    }
    return PhoneParts(
      phone: phone,
      speech: speech,
      ownRecognition: FakeOwnRecognition(),
      line: line,
      recordings: recordings,
      outside: outside,
      files: TemporaryFiles(base: () async => Directory(paths.temporary)),
      isInTalk: isInTalk,
      settle: signIns.settle,
    );
  }

  /// The ports of a gateway on the same machine are somebody else's.
  Future<void> _writeConfig() async {
    final file = File('${paths.phone.home}/config.json');
    // Version 1 brings its own.
    if (file.existsSync() || Directory(paths.oldVersion).existsSync()) return;
    final sockets = [
      for (var i = 0; i < 3; i++)
        await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
    ];
    hermesPort = sockets.first.port;
    openClawPort = sockets[1].port;
    final apiPort = sockets.last.port;
    for (final socket in sockets) {
      await socket.close();
    }
    file
      ..createSync(recursive: true)
      ..writeAsStringSync(
        jsonEncode({
          'gateway': {
            'enabled': false,
            'port': hermesPort,
            'openclaw_port': openClawPort,
            'peer_api_port': apiPort,
          },
          ...config,
        }),
      );
  }

  /// The user goes away, or comes back.
  void change({
    bool? isForeground,
    bool? isOnline,
    bool? isProven,
    List<String>? addresses,
  }) {
    final now = native.system.state;
    native.system.change(
      NativeStatus(
        batteryPercent: now.batteryPercent,
        isCharging: now.isCharging,
        isLowPowerMode: now.isLowPowerMode,
        thermal: now.thermal,
        transport: now.transport,
        isOnline: isOnline ?? now.isOnline,
        isProven: isProven ?? isOnline ?? now.isProven,
        isMetered: now.isMetered,
        isConstrained: now.isConstrained,
        hasVpn: now.hasVpn,
        localAddresses: addresses ?? now.localAddresses,
        timeZone: now.timeZone,
        locale: now.locale,
        isForeground: isForeground ?? now.isForeground,
      ),
    );
  }

  /// The process ends, and with it everything the system did for it.
  Future<void> endProcess() async {
    await app?.close();
    app = null;
    window = null;
    final launch = native.system.launch;
    native = FakeNative()..system.launch = launch;
  }

  /// The system ends the process without a word. What the next one finds is what
  /// was on the disk in that moment.
  Future<void> kill() async {
    final left = Directory('${root.path}/left');
    _copy(Directory(paths.support), left);
    await endProcess();
    Directory(paths.support).deleteSync(recursive: true);
    left.renameSync(paths.support);
  }

  static void _copy(Directory from, Directory to) {
    to.createSync(recursive: true);
    for (final entity in from.listSync(followLinks: false)) {
      final target =
          '${to.path}/${entity.uri.pathSegments.lastWhere((part) => part.isNotEmpty)}';
      switch (entity) {
        case Directory():
          _copy(entity, Directory(target));
        case File():
          entity.copySync(target);
        case Link():
          Link(target).createSync(entity.targetSync());
      }
    }
  }

  Future<void> close() async {
    await endProcess();
    phone.dispose();
    if (root.existsSync()) root.deleteSync(recursive: true);
  }
}

/// Waits for a value.
Future<T> until<T>(Live<T> live, bool Function(T value) isWanted) async {
  if (isWanted(live.value)) return live.value;
  return live.changes
      .firstWhere(isWanted)
      .timeout(const Duration(seconds: 30), onTimeout: () => live.value);
}

/// Waits until [isTrue], for things that nobody announces.
Future<void> eventually(
  FutureOr<bool> Function() isTrue, {
  Duration atMost = const Duration(seconds: 20),
}) async {
  final watch = Stopwatch()..start();
  while (!await isTrue()) {
    if (watch.elapsed > atMost) fail('It did not happen within $atMost');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}
