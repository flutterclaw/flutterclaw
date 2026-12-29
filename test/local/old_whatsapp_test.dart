import 'dart:convert';
import 'dart:io';

import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart' show ChannelFault;
import 'package:fc_whatsapp/fc_whatsapp.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/local/node/node_phone.dart';

import '../../packages/fc_whatsapp/test/import/version1_phone.dart';
import 'support.dart';

Future<WhatsAppClient> _whatsApp(WhatsAppPlace place) async =>
    FakeWhatsApp(account: FakeWhatsApp.sample);

/// The link that version 1 made, where it kept it.
Directory _link(TestPhone test) {
  final directory = Directory('${test.root.path}/whatsapp-auth');
  Version1Phone(directory).writeCredentials();
  return directory;
}

/// A phone that moved in before the link could be taken over.
Future<(TestPhone, Directory)> _movedIn() async {
  final test = TestPhone.empty()..whatsApp = _whatsApp;
  final directory = _link(test);
  await test.open();
  return (test, directory);
}

Future<void> _takeOver(NodePhone phone) async {
  final offered = next(phone.channels.oldWhatsApp, (number) => number == null);
  await phone.channels.takeOverOldWhatsApp();
  await offered;
}

String _keychain(TestPhone test) =>
    File('${test.root.path}/keychain').readAsStringSync();

/// The key of the store of WhatsApp, or null.
Object? _storeKey(TestPhone test) =>
    (jsonDecode(_keychain(test)) as Map<String, Object?>)[whatsAppKeyName];

void main() {
  test('the link of version 1 is offered, and taken over', () async {
    final (test, directory) = await _movedIn();
    final phone = test.now;
    expect(phone.channels.oldWhatsApp.value, FakeWhatsApp.sample.number);

    await _takeOver(phone);
    expect(
      await phone.channels.settingsOf('whatsapp'),
      containsPair('account', FakeWhatsApp.sample.number),
    );
    expect(
      File('${test.files.home}/whatsapp/whatsapp.db').existsSync(),
      isTrue,
    );
    // The keys in the clear go once ours work.
    await next(phone.channels.all, (_) => !directory.existsSync());
  });

  test('a link that is left is not offered again', () async {
    final (test, directory) = await _movedIn();
    await test.now.channels.declineOldWhatsApp();
    expect(test.now.channels.oldWhatsApp.value, isNull);
    final again = await test.reopen();
    expect(again.channels.oldWhatsApp.value, isNull);
    // Its keys wait until the data of version 1 is deleted.
    expect(directory.existsSync(), isTrue);
  });

  test('the keys of the old link count as data of version 1, and go with '
      'it', () async {
    final test = TestPhone.empty();
    final directory = _link(test);
    await test.open();
    final storage = test.now.storage;
    final before = await storage.facts();
    expect(before.hasOldWhatsAppLink, isTrue);
    expect(before.oldVersion, greaterThan(0));

    await storage.deleteOldVersion();
    expect(directory.existsSync(), isFalse);
    final after = await storage.facts();
    expect(after.hasOldWhatsAppLink, isFalse);
    expect(after.oldVersion, isNull);
  });

  test('a link that was deleted is not offered any more', () async {
    final (test, directory) = await _movedIn();
    await test.now.storage.deleteOldVersion();
    expect(directory.existsSync(), isFalse);
    expect(test.now.channels.oldWhatsApp.value, isNull);
  });

  test('erasing everything also erases them', () async {
    final test = TestPhone.empty();
    final directory = _link(test);
    await test.open();
    await test.now.storage.eraseEverything();
    expect(directory.existsSync(), isFalse);
  });

  test('a backup has nothing of the link, and keeps it when it is brought '
      'back', () async {
    final (test, _) = await _movedIn();
    await _takeOver(test.now);
    final database = File('${test.files.home}/whatsapp/whatsapp.db');
    final plain = (await test.now.storage.backUp().last).path!;
    final path = File(plain).renameSync('${test.root.path}/plain.tar.gz').path;
    final listing = await Process.run('tar', ['-tzf', path]);
    expect(listing.stdout, contains('home/state.db'));
    expect(listing.stdout, isNot(contains('whatsapp.db')));

    final made = (await test.now.storage.backUp(password: 'x').last).path!;
    final locked = File(made).renameSync('${test.root.path}/x.fcbackup').path;
    final key = _keychain(test);
    expect(key, contains(whatsAppKeyName));
    await test.now.storage.bringBack(locked, password: 'x').drain<void>();
    expect(database.existsSync(), isTrue, reason: 'it belongs to this phone');
    expect(_keychain(test), key);

    // Nor does another phone get it.
    final other = await TestPhone.start();
    await other.now.storage.bringBack(locked, password: 'x').drain<void>();
    await other.now.restart();
    await next(
      other.now.channels.all,
      (all) => all.any((one) => one.fault == ChannelFault.linkEnded),
    );
    expect(_storeKey(other), isNot(_storeKey(test)));
  });
}
