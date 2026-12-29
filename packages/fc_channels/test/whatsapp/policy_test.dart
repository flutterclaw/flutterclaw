import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_channels/src/adapter/channel_event.dart';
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

/// Somebody who links their own number shares it with everybody they know. What
/// those people write is none of the agent's business, and they must never
/// notice that there is one.
void main() {
  group('With the number of the owner, the adapter', () {
    late Connected own;

    setUp(() async => own = await Connected.open({'mode': 'self'}));

    test('keeps what others write to itself, and says nothing', () async {
      final logged = <String>[];
      Logger.root.level = Level.ALL;
      final logs = Logger.root.onRecord.listen((r) => logged.add('$r'));
      addTearDown(logs.cancel);

      const group = WaChatId(familyId);
      const own1 = WaChatId(ownLid);
      await own.client.receive('Secret of Ana', from: anaNumber, name: 'Ana');
      await own.client.receive('/help', from: anaNumber);
      await own.client.receive('/approve', from: anaNumber);
      await own.client.receive('Hi', from: anaNumber, group: group);
      await own.client.receive(
        'You, @111111111111111',
        from: anaNumber,
        group: group,
        mentions: {own1, const WaChatId(ownId)},
      );
      await own.client.receive(
        '',
        from: anaNumber,
        files: [fileOf(WaFileKind.image)],
      );

      expect(own.link.events, isEmpty);
      expect(own.client.log, isEmpty);
      expect(logged.join('\n'), isNot(contains('Secret')));
      expect(logged.join('\n'), isNot(contains(anaNumber)));
      expect(logged.join('\n'), isNot(contains('Ana')));
    });

    test('keeps what the owner writes to others to itself', () async {
      await own.client.ownerWrites('On my way', to: const WaChatId(anaId));
      await own.client.ownerWrites('Hi all', to: const WaChatId(familyId));
      expect(own.link.events, isEmpty);
      expect(own.client.log, isEmpty);
    });

    test('hands over what the owner writes to themselves', () async {
      await own.client.ownerWrites('Hello', id: 'A1');
      final event = own.link.events.single as MessageReceived;
      expect(event.text, 'Hello');
      expect(event.sender.id, 'self');
      expect(event.sender.aliases, containsAll([ownNumber, ownId, ownLid]));
      expect(event.chat.id, ownId);
      expect(event.chat.kind, ChatKind.direct);
      expect(event.isForUs, isTrue);
      expect(own.client.log, isEmpty, reason: 'no receipt to oneself');
    });

    test('knows the chat with oneself also by its other id', () async {
      await own.client.ownerWrites('Hello', to: const WaChatId(ownLid));
      expect(own.link.events.single.chat.id, ownId);
    });

    test('does not take its own answer for a task', () async {
      await own.client.ownerWrites('*Claw*\nDone', isFromThisDevice: true);
      expect(own.link.events, isEmpty);
    });

    test('leaves the answers of another phone with this app alone', () async {
      await own.client.ownerWrites('*Claw*\nDone', isFromAgent: true);
      expect(own.link.events, isEmpty);
    });

    test('takes a message of somebody else for nothing else', () async {
      // The chat is right and the writer is not, as a hostile server could say.
      await own.client.deliver(
        WaMessage(
          key: const WaMessageKey(
            chat: WaChatId(ownId),
            id: 'X',
            sender: WaChatId(anaId),
          ),
          at: DateTime.now(),
          text: '/approve',
        ),
      );
      expect(own.link.events, isEmpty);
    });

    test('writes to nobody else, whoever asks for it', () async {
      for (final chat in [anaId, anaNumber, anaLid, familyId, 'status', '']) {
        expect(await own.send('Hi', to: chat), isA<SendRefused>());
        await own.adapter.showTyping(target(chat), cancel: CancelToken.never);
        await (own.adapter as ChannelReactions).markSeen(
          target(chat),
          'a1:$anaId',
          cancel: CancelToken.never,
        );
      }
      expect(own.client.log, isEmpty);
      expect(await own.send('Hi', to: ownId), isA<SendSucceeded>());
      expect(own.client.sent.single.chat, const WaChatId(ownId));
    });
  });

  group('With the number of the owner, the phone', () {
    late TestRuntime phone;
    late FakeWhatsApp client;
    late LocalChannelHub hub;

    setUp(() async {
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

    test('never answers anybody else', () async {
      await client.receive('Hello?', from: anaNumber, name: 'Ana');
      await client.receive('/start', from: anaNumber);
      await client.ownerWrites('For you', to: const WaChatId(anaId));
      // The next word of the owner is answered, so the rest was dealt with.
      phone.model.says('Here I am.');
      await client.ownerWrites('Are you there?');
      await phone.until(() => client.sent.isNotEmpty);

      expect(client.sent.single.chat.value, ownId);
      expect(client.sent.single.message.text, contains('Here I am.'));
      expect(client.log, hasLength(1), reason: 'no receipt and no reaction');
      expect(hub.requests, isEmpty);
      expect(phone.model.requests, hasLength(1));
    });

    test('knows its owner at once, who may approve', () async {
      phone.model.says('Yes');
      await client.ownerWrites('Hello');
      await phone.until(() => client.sent.isNotEmpty);
      final settings = hub.settingsOf('whatsapp');
      expect(settings['owners'], contains('self'));
      expect(settings['dm_policy'], 'allowlist');
      // Only somebody who may approve hears this.
      await client.ownerWrites('/approve');
      await phone.until(() => client.sent.length == 2);
      expect(
        client.sent.last.message.text,
        contains('Nothing waits for your permission.'),
      );
    });
  });

  group('With a number for the agent, the adapter', () {
    late Connected agent;

    setUp(
      () async => agent = await Connected.open({
        'mode': 'number',
        'read_receipts': true,
      }),
    );

    test('hands over what others write', () async {
      await agent.client.receive(
        'Hello',
        from: anaNumber,
        name: 'Ana',
        aliases: {const WaChatId(anaLid)},
      );
      final event = agent.link.events.single as MessageReceived;
      expect(event.sender.id, anaId);
      expect(event.sender.name, 'Ana');
      expect(event.sender.aliases, containsAll([anaNumber, anaLid]));
      expect(event.chat.id, anaId);
      expect(agent.client.log, isEmpty, reason: 'nobody accepted Ana yet');
    });

    test('leaves alone what the owner writes by hand', () async {
      await agent.client.ownerWrites('I do it', to: const WaChatId(anaId));
      await agent.client.ownerWrites('Hi all', to: const WaChatId(familyId));
      expect(agent.link.events, isEmpty);
      await agent.client.ownerWrites('A note to the agent');
      expect(agent.link.events.single.sender.id, 'self');
    });

    test('ignores broadcasts, channels and the bot of Meta', () async {
      for (final chat in [
        'status@broadcast',
        '123456@broadcast',
        '123@newsletter',
        '867051314767696@bot',
        '13135550002@s.whatsapp.net',
      ]) {
        await agent.client.deliver(
          WaMessage(
            key: WaMessageKey(
              chat: WaChatId(chat),
              id: chat,
              sender: const WaChatId(anaId),
            ),
            at: DateTime.now(),
            text: 'News',
          ),
        );
      }
      expect(agent.link.events, isEmpty);
    });

    test('marks what the agent has taken on', () async {
      final reactions = agent.adapter as ChannelReactions;
      await agent.client.receive('One', from: anaNumber, id: 'a1');
      final event = agent.link.events.single as MessageReceived;
      await reactions.markSeen(
        target(event.chat.id),
        event.messageId!,
        cancel: CancelToken.never,
      );
      expect(agent.client.log, ['react $anaId a1: \u{1F440}']);
      // There is no such message, and not even one that could be.
      await reactions.markSeen(
        target(anaId),
        'unknown',
        cancel: CancelToken.never,
      );
      expect(agent.client.log, hasLength(1));
    });

    test('marks nothing when nobody is told what was read', () async {
      final quiet = await Connected.open({'mode': 'number'});
      await (quiet.adapter as ChannelReactions).markSeen(
        target(anaId),
        'a1:$anaId',
        cancel: CancelToken.never,
      );
      expect(quiet.client.log, isEmpty);
    });

    test('says that something was read only when the agent answers', () async {
      await agent.client.receive('One', from: anaNumber, id: 'a1');
      await agent.client.receive('Two', from: '34622222222', id: 'b1');
      expect(agent.client.read, isEmpty);
      await agent.adapter.showTyping(target(anaId), cancel: CancelToken.never);
      expect(agent.client.read.map((key) => key.id), ['a1']);
      await agent.send('Hello');
      expect(agent.client.read, hasLength(1), reason: 'once is enough');
    });
  });
}
