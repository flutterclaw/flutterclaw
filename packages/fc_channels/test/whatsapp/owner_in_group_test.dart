import 'package:fc_channels/src/adapter/service_client.dart';
import 'package:fc_channels/src/core/local_channel_hub.dart';
import 'package:fc_channels/src/whatsapp/whatsapp_channel.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:fc_whatsapp/fc_whatsapp.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:test/test.dart';

import '../core/support/light.dart';
import 'support.dart';

const _family = WaChatId(familyId);

/// What anybody in a group gets.
final Matcher _ofGroups = unorderedEquals([
  'clarify',
  'web_extract',
  'web_search',
]);

/// A group on WhatsApp that the owner has added, with their own number.
void main() {
  late TestRuntime phone;
  late FakeWhatsApp client;
  late LocalChannelHub hub;

  setUp(() async {
    phone = await TestRuntime.open(
      tearDown: addTearDown,
      host: FakeHost(tools: [lightTool]),
    );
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

  Future<void> add(JsonMap rules) => hub.configure(
    'whatsapp',
    settings: {
      'groups': {
        familyId: {'enabled': true, ...rules},
      },
    },
  );

  String textsTo(String chat) => [
    for (final sent in client.sent)
      if (sent.chat.value == chat) sent.message.text,
  ].join('\n');

  List<String> toolsOfLast() => [
    for (final tool in phone.model.requests.last.tools) tool.name,
  ];

  test('what the owner writes there from their phone has their rights, and '
      'the question comes to their own chat', () async {
    await add({'require_mention': false});
    phone.model.says('Here I am.');
    await client.ownerWrites('Are you there?');
    await phone.until(() => textsTo(ownId).contains('Here I am.'));

    phone.model.says('Hello Ana.');
    await client.receive('Light!', from: anaNumber, group: _family);
    await phone.until(() => textsTo(familyId).contains('Hello Ana.'));
    expect(toolsOfLast(), _ofGroups);

    phone.model
      ..calls('flash')
      ..says('It is on.');
    await client.ownerWrites('Light!', to: _family);
    await phone.until(() => textsTo(ownId).contains('yes or no'));
    expect(toolsOfLast(), containsAll(['write_file', 'memory']));
    expect(textsTo(familyId), isNot(contains('yes or no')));

    await client.receive('/approve', from: anaNumber, group: _family);
    await client.receive('yes', from: anaNumber, group: _family);
    await phone.until(() => textsTo(familyId).contains('does not work here'));
    expect(phone.runtime.interactions.open(), hasLength(1));
    await client.ownerWrites('Yes');
    await phone.until(() => textsTo(familyId).contains('It is on.'));
  });

  test(
    'the owner talks to the others there until they turn to the agent',
    () async {
      await add({});
      await client.ownerWrites('Dinner at eight', to: _family);
      phone.model.says('At eight.');
      await client.ownerWrites(
        'When was dinner?',
        to: _family,
        quoted: const WaQuoted(
          key: WaMessageKey(
            chat: _family,
            id: 'A1',
            sender: WaChatId(ownId),
            isOurs: true,
          ),
          text: 'Anything else?',
          isFromThisDevice: true,
        ),
      );
      await phone.until(() => textsTo(familyId).contains('At eight.'));
      final request = phone.model.requests.single;
      expect(request.messages.last.text, contains('Dinner at eight'));
    },
  );

  test('nobody can mention the agent, so its name is enough', () async {
    await add({});
    final name = phone.runtime.agents.defaultAgent.name;
    await client.receive('Dinner at eight', from: anaNumber, group: _family);
    phone.model.says('At eight.');
    await client.receive(
      'Hey $name, when is dinner?',
      from: anaNumber,
      group: _family,
    );
    await phone.until(() => textsTo(familyId).contains('At eight.'));
    phone.model.says('Still at eight.');
    await client.ownerWrites('And now, $name?', to: _family);
    await phone.until(() => textsTo(familyId).contains('Still at eight.'));
    expect(phone.model.requests, hasLength(2));
  });

  test('in a group that was not added the owner writes for people', () async {
    await client.ownerWrites('/help', to: _family);
    phone.model.says('Here I am.');
    await client.ownerWrites('Are you there?');
    await phone.until(() => textsTo(ownId).contains('Here I am.'));
    expect(textsTo(familyId), isEmpty);
    expect(phone.model.requests, hasLength(1));
  });
}
