import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_channels/src/adapter/channel_event.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_whatsapp/fc_whatsapp.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

import 'support.dart';

/// Somebody who links their own number shares it with everybody they know. What
/// people write whom the owner has not added is none of the agent's business, and
/// they must never notice that there is one.
void main() {
  group('With the number of the owner, the adapter', () {
    late Connected own;
    late JsonMap people;

    setUp(() async {
      people = {'dm_policy': 'allowlist'};
      own = await Connected.open({
        'mode': 'self',
        'read_receipts': true,
      }, people: () => people);
    });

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

    test('hands over what people write as soon as they are added', () async {
      await own.client.receive('Hello?', from: anaNumber);
      people = {
        'dm_policy': 'allowlist',
        'allow_from': [anaId],
      };
      await own.client.receive('Hello again', from: anaNumber, name: 'Ana');
      await own.client.receive('Hi', from: '34622222222');

      final event = own.link.events.single as MessageReceived;
      expect(event.text, 'Hello again');
      expect(event.chat.id, anaId);
      expect(event.sender.name, 'Ana');
      expect(own.client.connections, 1);
    });

    test('hands over what strangers write when the owner is asked', () async {
      people = {'dm_policy': 'ask'};
      await own.client.receive('Hello', from: anaNumber);
      expect(own.link.events.single.chat.id, anaId);
      expect(await own.send('Hi'), isA<SendRefused>());
      expect(
        await own.send('Your code', isApproved: true),
        isA<SendSucceeded>(),
      );
    });

    test('knows a group only after it was added', () async {
      const group = WaChatId(familyId);
      Future<void> mention() => own.client.receive(
        'You, @111111111111111',
        from: anaNumber,
        group: group,
        mentions: {const WaChatId(ownLid)},
      );
      people = {'dm_policy': 'open'};
      await mention();
      expect(own.link.events, isEmpty);
      expect(await own.send('Hi', to: familyId), isA<SendRefused>());

      people = {
        'dm_policy': 'allowlist',
        'groups': {
          familyId: {'enabled': true},
        },
      };
      await mention();
      expect((own.link.events.single as MessageReceived).isForUs, isTrue);
      expect(await own.send('Hi', to: familyId), isA<SendSucceeded>());
    });

    test('says that the owner has answered somebody by hand', () async {
      people = {
        'dm_policy': 'allowlist',
        'allow_from': [anaId],
      };
      await own.client.ownerWrites('On my way', to: const WaChatId(anaId));
      await own.client.ownerWrites(
        'Hi',
        to: const WaChatId('349@s.whatsapp.net'),
      );
      final event = own.link.events.single as AnsweredByOwner;
      expect(event.chat.id, anaId);
      expect(event.sender.name, isNull);
      expect(own.client.log, isEmpty);
    });

    test('answers those who are let in, with its name above', () async {
      people = {
        'dm_policy': 'allowlist',
        'allow_from': [anaId],
      };
      await own.client.receive('Hello', from: anaNumber, id: 'a1');
      await own.adapter.showTyping(target(anaId), cancel: CancelToken.never);
      await (own.adapter as ChannelReactions).markSeen(
        target(anaId),
        'a1:$anaId',
        cancel: CancelToken.never,
      );
      expect(await own.send('Hi Ana'), isA<SendSucceeded>());
      expect(own.sent.text, '*Claw*\nHi Ana');
      expect(own.client.log, [
        'read $anaId a1',
        'typing $anaId',
        'react $anaId a1: \u{1F440}',
        'send $anaId: *Claw*\nHi Ana',
      ]);
    });

    test('answers somebody whom the settings know by another id', () async {
      people = {
        'dm_policy': 'allowlist',
        'allow_from': [anaLid],
      };
      expect(await own.send('Hi'), isA<SendRefused>());
      await own.client.receive(
        'Hello',
        from: anaNumber,
        aliases: {const WaChatId(anaLid)},
      );
      expect(await own.send('Hi'), isA<SendSucceeded>());
    });

    test('answers a mobile number that was added without its mark', () async {
      const written = '541123456789@s.whatsapp.net';
      const theirs = '5491123456789@s.whatsapp.net';
      people = {
        'dm_policy': 'allowlist',
        'allow_from': [written],
      };
      await own.client.receive('Hello', from: '5491123456789');
      expect(own.link.events.single.chat.id, theirs);
      expect(await own.send('Hi', to: theirs), isA<SendSucceeded>());
    });

    test('stops answering when somebody is taken from the list', () async {
      people = {
        'dm_policy': 'allowlist',
        'allow_from': [anaId],
      };
      await own.client.receive('Hello', from: anaNumber);
      people = {'dm_policy': 'allowlist'};
      expect(await own.send('Hi Ana'), isA<SendRefused>());
      expect(own.client.log, isEmpty);
    });

    test('marks what it takes from the owner, whatever is set', () async {
      final quiet = await Connected.open({'mode': 'self'});
      await quiet.client.ownerWrites('Hello', id: 'A1');
      final event = quiet.link.events.single as MessageReceived;
      await (quiet.adapter as ChannelReactions).markSeen(
        target(event.chat.id),
        event.messageId!,
        cancel: CancelToken.never,
      );
      expect(quiet.client.log, ['react $ownId A1: \u{1F440}']);
    });

    test('says which groups it is in', () async {
      own.client.knownGroups = const [
        WaGroup(id: WaChatId(familyId), title: 'Family', size: 4),
      ];
      final groups = await (own.adapter as ListsGroups).groups(
        cancel: CancelToken.never,
      );
      expect(groups.single.id, familyId);
      expect(groups.single.title, 'Family');
      expect(groups.single.members, 4);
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

    test('writes to nobody else unless the owner agreed', () async {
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
      expect(
        await own.send('I am late', to: anaNumber, isApproved: true),
        isA<SendSucceeded>(),
      );
      expect(own.client.sent.last.chat, const WaChatId(anaId));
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
