import 'dart:async';
import 'dart:io';

import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_daemon/src/whatsapp_opener.dart' show whatsAppStoreKey;
import 'package:fc_runtime/testing.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:test/test.dart';

import 'support/version1_link.dart';

void main() {
  late Directory folder;
  late FakeHost host;
  late FakeWhatsApp client;
  late bool storeWasThere;

  Directory link() => Directory('${folder.path}/documents/whatsapp-auth');

  setUp(() {
    folder = Directory.systemTemp.createTempSync('fc_version1_');
    host = FakeHost();
    client = FakeWhatsApp(account: FakeWhatsApp.sample);
    storeWasThere = false;
    writeVersion1Link(link(), number: FakeWhatsApp.sample.number);
  });
  tearDown(() => folder.deleteSync(recursive: true));

  Future<LocalNode> start({Map<String, Object?>? whatsApp}) async {
    final node = await LocalNode.start(
      NodeOptions(
        home: '${folder.path}/data',
        version: '2.0.0',
        version1Documents: '${folder.path}/documents',
      ),
      host: host,
      configure: {
        'gateway': {'enabled': false},
        if (whatsApp != null) 'channels': {'whatsapp': whatsApp},
      },
      llm: ({required providers, required credentials, required environment}) =>
          ScriptedModel(),
      whatsApp: (place) async {
        storeWasThere = File(place.database).existsSync();
        return client;
      },
    );
    addTearDown(node.close);
    return node;
  }

  test('after the update the link is taken over and goes on', () async {
    final node = await start(
      whatsApp: {
        'enabled': true,
        'account': FakeWhatsApp.sample.number,
        'mode': 'self',
      },
    );
    await client.connected;
    expect(storeWasThere, isTrue, reason: 'the keys are in before it opens');
    // The keys in the clear go once ours work.
    await _until(() => !link().existsSync());
    expect(node.version1WhatsApp!.offer, isNull);
  });

  test('a phone that had moved in before is asked, and goes on', () async {
    final node = await start();
    expect(node.version1WhatsApp!.offer, FakeWhatsApp.sample.number);
    expect(File(whatsAppDatabase('${folder.path}/data')).existsSync(), isFalse);
    expect(link().existsSync(), isTrue);

    await node.version1WhatsApp!.accept();
    await client.connected;
    expect(node.runtime.config.value('channels.whatsapp'), {
      'enabled': true,
      'account': FakeWhatsApp.sample.number,
      'mode': 'self',
      'dm_policy': 'allowlist',
      'owners': ['self', '${FakeWhatsApp.sample.number}@s.whatsapp.net'],
    });
    expect(File(whatsAppDatabase('${folder.path}/data')).existsSync(), isTrue);
    await _until(() => !link().existsSync());
  });

  test('the offer stands when the app ends in the middle of it', () async {
    await (await start()).close();
    final key = await whatsAppStoreKey(host.secrets);
    final ending = Version1WhatsApp(
      documents: '${folder.path}/documents',
      database: whatsAppDatabase('${folder.path}/data'),
      key: () async => key,
      settings: () => null,
      turnOn: (_) async => throw StateError('The app ends'),
    );
    addTearDown(ending.close);
    await expectLater(ending.accept(), throwsStateError);

    final node = await start();
    expect(node.version1WhatsApp!.offer, FakeWhatsApp.sample.number);
    await node.version1WhatsApp!.accept();
    await client.connected;
    expect(node.version1WhatsApp!.offer, isNull);
    await _until(() => !link().existsSync());
  });

  test('who declines is not asked again, and keeps the keys', () async {
    var node = await start();
    node.version1WhatsApp!.decline();
    expect(node.version1WhatsApp!.offer, isNull);
    await node.close();
    node = await start();
    expect(node.version1WhatsApp!.offer, isNull);
    expect(File('${link().path}/creds.json').existsSync(), isTrue);
  });

  test('a channel for another number leaves the keys alone', () async {
    client = FakeWhatsApp(account: FakeWhatsApp.sample);
    writeVersion1Link(link(), number: '34699999999');
    final node = await start(
      whatsApp: {'enabled': true, 'account': FakeWhatsApp.sample.number},
    );
    await client.connected;
    expect(storeWasThere, isFalse);
    expect(node.version1WhatsApp!.offer, isNull);
    expect(link().existsSync(), isTrue);
  });
}

Future<void> _until(bool Function() condition) async {
  while (!condition()) {
    await Future<void>.delayed(Duration.zero);
  }
}
