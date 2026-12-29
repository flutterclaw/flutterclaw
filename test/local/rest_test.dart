import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_daemon/fc_daemon.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/local/this_phone.dart';

import 'support.dart';

/// A phone with a home that 2.0.0 really made of the data of version 1, which is
/// still there. Nothing in it goes out into the network.
Future<TestPhone> _updatedFrom200() async {
  final test = TestPhone.empty()..config = null;
  final unpacked = Process.runSync('tar', [
    '-xzf',
    'packages/fc_daemon/test/fixtures/moved-2.0.0.tar.gz',
    '-C',
    test.root.path,
  ]);
  expect(unpacked.exitCode, 0, reason: '${unpacked.stderr}');
  Directory('${test.root.path}/documents/flutterclaw')
      .renameSync('${test.root.path}/old');
  Directory('${test.root.path}/moved/flutterclaw').renameSync(test.files.home);

  final settings = File('${test.files.home}/config.json');
  final config = tryDecodeJsonObject(settings.readAsStringSync())!;
  settings.writeAsStringSync(
    jsonEncode({
      ...config,
      'gateway': {'enabled': false},
      'mcp_servers': <String, Object?>{},
      'channels': <String, Object?>{},
    }),
  );
  final outside = tryDecodeJsonObject(
    File('${test.root.path}/outside.json').readAsStringSync(),
  )!;
  for (final MapEntry(:key, :value) in outside.object('moved')!.entries) {
    await test.keychain.write(key, '$value');
  }
  final old = outside.object('version1')!;
  test.readOldSecret = (key) async => old[key] as String?;
  return test;
}

List<String> _routineIds(LocalNode node) => [
  for (final job in node.runtime.cron.jobs()) job.id,
];

Future<void> _deleteRule(LocalNode node) =>
    node.runtime.cron.delete('read-news');

MigrationReport _reportOf(ThisPhone phone) =>
    (phone.state.value as PhoneReady).movedIn!;

void main() {
  test('what 2.0.0 left behind comes with the first start', () async {
    final test = await _updatedFrom200();
    var phone = await test.open();
    expect(await phone.there(_routineIds), contains('read-news'));
    expect(_reportOf(phone).later!.counts.routines, 7);
    expect(await test.keychain.read('skills_hub_token'), isNotNull);

    // What somebody deletes now stays away.
    await phone.there(_deleteRule);
    phone = await test.reopen();
    expect(await phone.there(_routineIds), isNot(contains('read-news')));
    expect(_reportOf(phone).later!.counts.routines, 7);
  });

  test('the phone also starts without it', () async {
    final test = await _updatedFrom200();
    final readOld = test.readOldSecret;
    test.readOldSecret = (key) async => throw StateError('locked');
    var phone = await test.open();
    expect(await phone.there(_routineIds), contains('morning'));
    expect(_reportOf(phone).later, isNull);

    test.readOldSecret = readOld;
    phone = await test.reopen();
    expect(await phone.there(_routineIds), contains('read-news'));
    expect(_reportOf(phone).later, isNotNull);
  });
}
