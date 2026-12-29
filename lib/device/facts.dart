import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:math';

import 'package:fc_native/fc_native.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:logging/logging.dart';

import 'error_kind.dart';

final _log = Logger('phone.facts');

final _idForm = RegExp(r'^[0-9a-f]{32}$');

/// The random id of this installation, kept in [directory].
///
/// A new one is made where none can be read. It is written next to its place
/// and renamed, so that an app killed meanwhile leaves no half of an id.
Future<String> installationId(Directory directory, {Random? random}) async {
  final file = File('${directory.path}/phone_id');
  try {
    if (file.existsSync()) {
      final stored = (await file.readAsString()).trim();
      if (_idForm.hasMatch(stored)) return stored;
    }
  } on IOException catch (error) {
    _log.warning('reading the id: ${kindOf(error)}');
  } on FormatException {
    _log.warning('the stored id is not text');
  }
  final source = random ?? Random.secure();
  final id = [
    for (var i = 0; i < 16; i++)
      source.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
  try {
    await directory.create(recursive: true);
    final next = File('${file.path}.new');
    await next.writeAsString(id, flush: true);
    await next.rename(file.path);
  } on IOException catch (error) {
    // The id lasts until the app ends, and the next start tries again.
    _log.warning('storing the id: ${kindOf(error)}');
  }
  return id;
}

/// A phone that does not say what it is can do less, but the app works.
Future<NativeInfo> infoOf(NativeSystem system) async {
  try {
    return await system.info();
  } on NativeException catch (error) {
    _log.warning('the phone does not say what it is: ${error.code.name}');
    return NativeInfo(
      osVersion: '',
      apiLevel: 0,
      manufacturer: '',
      model: '',
      deviceName: '',
      isTablet: false,
      appVersion: '',
      buildNumber: '',
      packageName: '',
      flavor: '',
      hasSandbox: false,
      hasScreenControl: false,
      hasLiveRuns: false,
    );
  }
}

PhoneFacts phoneFacts({
  required NativeInfo info,
  required String id,
  required bool isAndroid,
  required String language,
  required Abi abi,
}) {
  final model = info.model.trim().isEmpty
      ? (isAndroid ? 'Android phone' : 'iPhone')
      : info.model.trim();
  final name = info.deviceName.trim();
  return PhoneFacts(
    id: id,
    name: name.isEmpty ? model : name,
    model: model,
    isAndroid: isAndroid,
    systemVersion: info.osVersion,
    appVersion: info.appVersion,
    appBuild: info.buildNumber,
    language: language,
    architecture: _architecture(abi),
  );
}

String _architecture(Abi abi) => switch (abi) {
  Abi.androidArm64 || Abi.iosArm64 => 'arm64',
  Abi.androidArm || Abi.iosArm => 'arm',
  Abi.androidX64 || Abi.iosX64 => 'x64',
  // Desktops, where only tests run.
  _ => abi.toString().contains('arm64') ? 'arm64' : 'x64',
};
