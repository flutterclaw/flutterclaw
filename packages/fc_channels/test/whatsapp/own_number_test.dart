import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_channels/src/adapter/service_client.dart';
import 'package:fc_channels/src/core/local_channel_hub.dart';
import 'package:fc_channels/src/whatsapp/whatsapp_channel.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:fc_whatsapp/fc_whatsapp.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

import 'support.dart';

/// A phone that is linked with the number its owner uses with everybody.
void main() {
  late TestRuntime phone;
  late FakeWhatsApp client;
  late LocalChannelHub hub;
  late List<String> logged;

  setUp(() async {
    logged = [];
    Logger.root.level = Level.ALL;
    final logs = Logger.root.onRecord.listen((r) => logged.add('$r'));
    addTearDown(logs.cancel);
    phone = await TestRuntime.open(tearDown: addTearDown);
    client = FakeWhatsApp();
    final http = ServiceClient();
    addTearDown(http.close);
    hub = LocalChannelHub(
      phone.runtime,
      kinds: [WhatsAppChannel(() async => client)],
      http: http,
      partsWindow: const Duration(milliseconds: 5),
    );
    addTearDown(hub.close);
    phone.runtime.attachChannels(hub);
    await hub.start();
    final linking = hub
        .link('whatsapp', const LinkByCode(ownNumber))
        .drain<void>();
    await client.linkAsked;
    client.finishLink();
    await linking;
    await phone.until(() => hub.canSend('whatsapp'));
  });

  Future<void> set(JsonMap settings) =>
      hub.configure('whatsapp', settings: settings);

  Future<void> atRest() =>
      phone.until(() => phone.runtime.sessions.active.isEmpty);

  /// Has the owner write and waits for the answer, so that everything that came
  /// before was dealt with.
  Future<void> afterTheOwner() async {
    final before = client.sent.length;
    phone.model.says('Here I am.');
    await client.ownerWrites('Are you there?');
    await phone.until(() => client.sent.length > before);
    expect(client.sent.last.chat.value, ownId);
    await atRest();
  }

  /// Everything the phone has written, as one text.
  String everythingStored() => [
    for (final file in phone.directory.listSync(recursive: true))
      if (file is File) latin1.decode(file.readAsBytesSync()),
  ].join('\n');

  test('it begins with an empty list', () {
    final settings = hub.settingsOf('whatsapp');
    expect(settings['dm_policy'], 'allowlist');
    expect(settings['allow_from'], isNull);
  });

  test('somebody who was not added leaves no trace anywhere', () async {
    client.files['/photo'] = Uint8List(8);
    await client.receive('Secret of Ana', from: anaNumber, name: 'Ana Luz');
    await client.receive('/start', from: anaNumber, name: 'Ana Luz');
    await client.receive(
      '',
      from: anaNumber,
      name: 'Ana Luz',
      files: [fileOf(WaFileKind.image, path: '/photo')],
    );
    await client.receive(
      'Secret of the group',
      from: anaNumber,
      group: const WaChatId(familyId),
      mentions: {const WaChatId(ownId)},
    );
    await client.ownerWrites('Secret for Ana', to: const WaChatId(anaId));
    await afterTheOwner();

    expect(client.sent, hasLength(1));
    expect(client.read, isEmpty);
    expect(client.log.where((line) => !line.contains(ownId)), isEmpty);
    expect(hub.requests, isEmpty);
    expect(hub.channels.single.names.keys, ['self']);
    expect(phone.host.notifier.history, isEmpty);
    expect(phone.model.requests, hasLength(1));
    final everything = '${everythingStored()}\n${logged.join('\n')}';
    expect(everything, contains('Are you there?'), reason: 'the search works');
    for (final trace in ['Secret', 'Ana Luz', anaNumber, familyId]) {
      expect(everything, isNot(contains(trace)));
    }
  });

  test('somebody the owner adds is answered over the same link', () async {
    await client.receive('Hello?', from: anaNumber, name: 'Ana');
    await set({
      'allow_from': [anaId],
    });
    phone.model.says('Hello Ana.');
    await client.receive('Are you there?', from: anaNumber, name: 'Ana');
    await phone.until(() => client.sent.isNotEmpty);

    expect(client.sent.single.chat.value, anaId);
    expect(client.sent.single.message.text, contains('Hello Ana.'));
    expect(client.connections, 1);
    expect(phone.model.requests.single.toString(), isNot(contains('Hello?')));
  });

  test('only the chat with oneself can approve', () async {
    await set({
      'allow_from': [anaId],
      // What the settings say about owners means nothing with this number.
      'owners': ['self', anaId],
    });
    await client.receive('/approve', from: anaNumber);
    await phone.until(() => client.sent.isNotEmpty);
    expect(
      client.sent.single.message.text,
      isNot(contains('Nothing waits for your permission.')),
    );
    await client.ownerWrites('/approve');
    await phone.until(() => client.sent.length == 2);
    expect(client.sent.last.chat.value, ownId);
    expect(
      client.sent.last.message.text,
      contains('Nothing waits for your permission.'),
    );
  });

  test('when the owner wants to be asked, new people are told', () async {
    await set({'dm_policy': 'ask'});
    await client.receive('Hello?', from: anaNumber, name: 'Ana');
    await phone.until(() => client.sent.isNotEmpty);
    expect(client.sent.single.chat.value, anaId);
    expect(client.sent.single.message.text, contains('my owner has allowed'));
    expect(hub.requests.single.senderId, anaId);

    phone.model.says('Now I can talk.');
    await hub.decide(hub.requests.single.id, allow: true);
    await client.receive('And now?', from: anaNumber, name: 'Ana');
    await phone.until(
      () => client.sent.any((s) => s.message.text.contains('Now I can talk.')),
    );
  });

  test('a mention in another group is not even a question', () async {
    await set({'dm_policy': 'ask'});
    await client.receive(
      'Where are you, @34600000000?',
      from: anaNumber,
      group: const WaChatId(familyId),
      mentions: {const WaChatId(ownId)},
    );
    await afterTheOwner();
    expect(client.sent, hasLength(1));
    expect(hub.requests, isEmpty);
  });

  test('an answer of the owner by hand ends that of the agent', () async {
    await set({
      'allow_from': [anaId],
    });
    final thinking = phone.model.waits(then: 'Too late.');
    await client.receive('When do you come?', from: anaNumber);
    await thinking.reached;
    await client.ownerWrites('At eight', to: const WaChatId(anaId));
    thinking.open();
    await atRest();
    await afterTheOwner();
    expect(client.sent, hasLength(1), reason: 'only the one to the owner');
  });

  test('the chat with oneself works also when others get nothing', () async {
    await set({'dm_policy': 'off'});
    await afterTheOwner();
  });

  test('a tool writes to anybody once the owner agreed', () async {
    phone.model
      ..calls('send_message', {
        'action': 'send',
        'target': 'whatsapp:+$anaNumber',
        'message': 'I am late',
      })
      ..says('Told her.');
    final admission = await phone.submit('Tell Ana that I am late');
    final prompt = (await phone.next<PromptOpened>()).prompt as ApprovalPrompt;
    expect(prompt.action, contains('+$anaNumber'));
    expect(prompt.action, contains('I am late'));
    expect(prompt.choices, contains(ApprovalChoice.always));
    expect(client.sent, isEmpty);
    await phone.runtime.interactions.approve(
      prompt.id,
      ApprovalChoice.once,
      by: Principal.owner,
    );
    await phone.endOf(admission);
    expect(client.sent.single.chat.value, anaId);
    expect(client.sent.single.message.text, contains('I am late'));
  });
}
