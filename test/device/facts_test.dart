import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'package:fc_native/fc_native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/facts.dart';

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('facts');
  });
  tearDown(() => directory.delete(recursive: true));

  test('the id is made once and kept', () async {
    final first = await installationId(directory, random: Random(1));
    expect(first, matches(r'^[0-9a-f]{32}$'));
    expect(await installationId(directory, random: Random(2)), first);
  });

  test('a damaged file gets a new id', () async {
    await File('${directory.path}/phone_id').writeAsString('half');
    final id = await installationId(directory, random: Random(1));
    expect(id, matches(r'^[0-9a-f]{32}$'));
    expect(await installationId(directory), id);
  });

  test('the name falls back to the model', () {
    final facts = phoneFacts(
      info: NativeInfo(
        osVersion: '15',
        apiLevel: 35,
        manufacturer: 'Acme',
        model: 'One',
        deviceName: '',
        isTablet: false,
        appVersion: '2.0.0',
        buildNumber: '7',
        packageName: 'p',
        flavor: 'full',
        hasSandbox: true,
        hasScreenControl: true,
        hasLiveRuns: true,
      ),
      id: 'a',
      isAndroid: true,
      language: 'es-AR',
      abi: Abi.androidArm64,
    );
    expect(facts.name, 'One');
    expect(facts.architecture, 'arm64');
    expect(facts.system, 'Android');
  });
}
