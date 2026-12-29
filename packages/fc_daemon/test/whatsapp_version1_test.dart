import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/testing.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:test/test.dart';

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
    _writeLink(link(), number: FakeWhatsApp.sample.number);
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
    _writeLink(link(), number: '34699999999');
    final node = await start(
      whatsApp: {'enabled': true, 'account': FakeWhatsApp.sample.number},
    );
    await client.connected;
    expect(storeWasThere, isFalse);
    expect(node.version1WhatsApp!.offer, isNull);
    expect(link().existsSync(), isTrue);
  });
}

/// The directory of version 1 with a link to [number], with as much in it as
/// the store needs.
void _writeLink(Directory directory, {required String number}) {
  final random = Random.secure();
  List<int> bytes(int length) => [
    for (var i = 0; i < length; i++) random.nextInt(256),
  ];
  String key(int length) => base64Encode(bytes(length));
  Map<String, Object?> pair() => {'private': key(32)};
  directory.createSync(recursive: true);
  File('${directory.path}/creds.json').writeAsStringSync(
    jsonEncode({
      'noiseKey': pair(),
      'signedIdentityKey': pair(),
      'signedPreKey': {'keyId': 1, 'keyPair': pair(), 'signature': key(64)},
      'registrationId': 99,
      'me': {'id': '$number:3@s.whatsapp.net'},
      // What the phone of the owner signed: details, key and two signatures.
      'account': base64Encode([
        0x0a, 1, 7, //
        0x12, 32, ...bytes(32),
        0x1a, 64, ...bytes(64),
        0x22, 64, ...bytes(64),
      ]),
    }),
  );
}

Future<void> _until(bool Function() condition) async {
  while (!condition()) {
    await Future<void>.delayed(Duration.zero);
  }
}
