import 'dart:io' show Platform;

import 'package:fc_core/fc_core.dart' show Clock, SystemClock;
import 'package:fc_daemon/fc_daemon.dart' show WhatsAppFactory, linkedWhatsApp;
import 'package:fc_llm/fc_llm.dart' show LlmBackendFactory;
import 'package:fc_native/fc_native.dart' show Native;

import '../../host/secrets/phone_secrets.dart';
import '../../host/secrets/secret_vault.dart';
import '../app_paths.dart';
import 'old_keychain.dart';
import 'phone_parts.dart';

/// Everything outside of the app that it is made with. Tests bring their own.
final class Surroundings {
  Surroundings({
    required this.native,
    required this.paths,
    required this.isAndroid,
    required this.secrets,
    required this.deleteOldSecrets,
    required this.makePhone,
    this.llm,
    this.whatsApp = linkedWhatsApp,
    this.clock = const SystemClock(),
  });

  static Future<Surroundings> ofSystem() async {
    final paths = await AppPaths.ofSystem();
    final native = Native.platform();
    final secrets = PhoneSecrets(const PluginVault());
    return Surroundings(
      native: native,
      paths: paths,
      isAndroid: Platform.isAndroid,
      secrets: secrets,
      deleteOldSecrets: emptyOldKeychain,
      makePhone: realPhone(
        native: native,
        paths: paths,
        secrets: secrets,
        isAndroid: Platform.isAndroid,
      ),
    );
  }

  final Native native;
  final AppPaths paths;
  final bool isAndroid;

  /// The keychain. Version 1 used the same one, under names of its own.
  final PhoneSecrets secrets;
  final Future<void> Function({bool keepsSignIns}) deleteOldSecrets;
  final PhoneMaker makePhone;

  /// Plays the models. A top-level function, because it goes to another isolate.
  final LlmBackendFactory? llm;

  /// Makes the client of WhatsApp. Also top-level.
  final WhatsAppFactory whatsApp;
  final Clock clock;

  DateTime now() => clock.now().toLocal();
}
