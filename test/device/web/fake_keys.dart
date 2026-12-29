import 'dart:io';

import 'package:fc_client/fc_client.dart' show KeyStore;
import 'package:fc_core/fc_core.dart' show Clock, SystemClock;
import 'package:flutterclaw/device/web/kept_sign_ins.dart';
import 'package:flutterclaw/device/web/old_sign_ins.dart';
import 'package:flutterclaw/host/secrets/phone_secrets.dart';

/// The keychain of a phone.
final class FakeKeys implements KeyStore {
  final Map<String, String> values = {};
  bool isLocked = false;

  void _check() {
    if (isLocked) throw const SecretsUnavailable('locked');
  }

  @override
  Future<String?> read(String name) async {
    _check();
    return values[name];
  }

  @override
  Future<void> write(String name, String value) async {
    _check();
    values[name] = value;
  }

  @override
  Future<void> delete(String name) async {
    _check();
    values.remove(name);
  }
}

/// The saved sign-ins of a phone whose files are in [root], where those of
/// version 1 are in `old`.
KeptSignIns signInsIn(
  Directory root, {
  FakeKeys? keys,
  Clock clock = const SystemClock(),
}) {
  final store = keys ?? FakeKeys();
  return KeptSignIns(
    directory: Directory('${root.path}/${KeptSignIns.folder}'),
    keys: store,
    old: OldSignIns(
      directory: Directory('${root.path}/old/${OldSignIns.folder}'),
      done: File('${root.path}/${KeptSignIns.folder}/version_1_done'),
      keys: store,
    ),
    clock: clock,
  );
}
