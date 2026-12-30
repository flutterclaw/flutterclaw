import 'dart:async';
import 'dart:convert';

import 'package:fc_channels/fc_channels.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'support/bench.dart';

/// Chats of version 1, of which it wrote down nothing but an id.
void main() {
  late TestRuntime phone;
  late Bench bench;
  setUp(() async => phone = await TestRuntime.open(tearDown: addTearDown));

  String? stored(String what) =>
      phone.runtime.storage.read('channels.telegram.$what');
  void hadGroups(List<String> ids) => phone.runtime.storage.write(
    'channels.telegram.old_groups',
    jsonEncode(ids),
  );

  /// Everybody could write there, and [people] and whoever is in [chats] did.
  void wasOpen({
    List<String> people = const [],
    List<String> chats = const [],
  }) => phone.runtime.storage.write(
    'channels.telegram.old_people',
    jsonEncode({'people': people, 'chats': chats}),
  );

  /// Connects, with nobody in the settings.
  Future<void> open({JsonMap rules = const {}}) async =>
      bench = await Bench.open(
        phone: phone,
        rules: {'allow_from': null, 'owners': null, ...rules},
      );

  MessageReceived message(
    String text,
    ChatRef chat, {
    String from = 'eve',
    bool isBot = false,
  }) => MessageReceived(
    id: bench.channel.nextId(),
    chat: chat,
    sender: SenderRef(id: from, name: 'Name of $from', isBot: isBot),
    at: DateTime.now().toUtc(),
    text: text,
    isForUs: chat.kind == ChatKind.direct,
  );

  Future<void> write(
    String text,
    ChatRef chat, {
    String from = 'eve',
    bool isBot = false,
  }) => bench.channel.deliver(message(text, chat, from: from, isBot: isBot));

  ChatRef private(String id) => ChatRef(id: id, kind: ChatKind.direct);
  final thread = ChatRef(
    id: 'news',
    threadId: '77',
    kind: ChatKind.group,
    title: 'plans',
    formerly: [private('77')],
  );

  SessionRecord? at(String place) =>
      phone.runtime.sessions.findByKey('agent:default:telegram:$place');

  /// A conversation of version 1.
  Future<String> hadChat(String id) async {
    final session = await phone.newSession(
      source: 'telegram',
      key: 'agent:default:telegram:direct:$id',
    );
    await phone.runtime.sessions.append(session.id, [
      MessageRecord(
        id: 0,
        sessionId: session.id,
        role: 'user',
        at: DateTime.now().toUtc(),
        text: 'The dog is called Rex',
      ),
    ]);
    return session.id;
  }

  group('a group', () {
    test('goes on when it proves to be one', () async {
      hadGroups(['g', 'direct']);
      await open();
      // As there: everybody, and without a mention.
      await write('Hi', const ChatRef(id: 'g', kind: ChatKind.group));
      await bench.sent(1);
      expect(bench.settings.object('groups'), {
        'g': {'enabled': true, 'require_mention': false},
      });
      expect(stored('old_groups'), '["direct"]');
      await write('Hi', const ChatRef(id: 'other', kind: ChatKind.group));
      expect(bench.hub.requests, isEmpty);
      expect(bench.channel.sent, hasLength(1));
      // What turns out to be private is none.
      await write('Hi', private('direct'));
      expect(stored('old_groups'), isNull);
    });

    test('goes on for a thread in it, which the rules do not know', () async {
      hadGroups(['77']);
      await open();
      await write('Hi', thread);
      await bench.sent(1);
      expect(bench.settings.object('groups'), {
        'news': {'enabled': true, 'require_mention': false},
      });
      expect(stored('old_groups'), isNull);
      expect(bench.channel.sent.single.target.threadId, '77');
    });

    test('stays as the owner has decided', () async {
      hadGroups(['77', 'off']);
      await open(
        rules: {
          'groups': {
            'off': {'enabled': false},
          },
        },
      );
      await bench.channel.receive('Hi bot', group: 'news', from: 'eve');
      await bench.hub.decide(bench.hub.requests.single.id, allow: false);
      await write('Hi', thread);
      await write('Hi', const ChatRef(id: 'off', kind: ChatKind.group));
      expect(bench.settings.object('groups'), {
        'off': {'enabled': false},
      });
      expect(stored('old_groups'), isNull);
      expect(phone.model.requests, isEmpty);
    });
  });

  group('a conversation', () {
    test('goes on where its chat turns out to be', () async {
      final id = await hadChat('77');
      hadGroups(['77']);
      await open();
      await write('What is it called?', thread);
      await bench.sent(1);
      final session = at('group:news:thread:77')!;
      expect(session.id, id);
      expect(
        (session.chatType, session.chatId, session.threadId),
        ('group', 'news', '77'),
      );
      expect(at('direct:77'), isNull);
      expect(phone.model.requests.single.messages, hasLength(2));
    });

    test('goes on also if the app had ended before it moved', () async {
      final id = await hadChat('77');
      await open(
        rules: {
          'groups': {
            'news': {'enabled': true, 'require_mention': false},
          },
        },
      );
      await write('What is it called?', thread);
      await bench.sent(1);
      await bench.crash();
      await write('And now?', thread);
      await bench.sent(2);
      expect(at('group:news:thread:77')!.id, id);
      expect(phone.model.requests.last.messages, hasLength(4));
    });

    test('goes on with the agent that answers there', () async {
      final id = await hadChat('77');
      final work = await phone.runtime.agents.create(
        const AgentDraft(name: 'Work'),
      );
      await open(
        rules: {
          'groups': {
            'news': {
              'enabled': true,
              'require_mention': false,
              'agent': work.id,
            },
          },
        },
      );
      await write('What is it called?', thread);
      await bench.sent(1);
      expect(phone.model.requests.single.messages, hasLength(1));
      expect(at('direct:77')!.id, id, reason: 'that one was with another');
    });

    test('of a stranger does not go on until they are let in', () async {
      final id = await hadChat('5551');
      await open(rules: {'dm_policy': 'open'});
      final chat = ChatRef(
        id: 'uuid',
        kind: ChatKind.direct,
        formerly: [private('5551')],
      );
      await write('What is it called?', chat);
      await bench.sent(1);
      expect(phone.model.requests.single.messages, hasLength(1));
      await bench.hub.configure(
        'telegram',
        settings: {
          'allow_from': ['eve'],
        },
      );
      await write('And now?', chat);
      await bench.sent(2);
      expect(at('direct:uuid')!.id, id);
      expect(phone.model.requests.last.messages, hasLength(2));
    });
  });

  group('people', () {
    for (final policy in ['open', 'ask']) {
      test('the only one is let in by their message, with "$policy"', () async {
        final id = await hadChat('9001');
        wasOpen(chats: ['9001', 'g']);
        await open(rules: {'dm_policy': policy});
        bench.channel.isPrivate = (chat) async => chat == '9001';
        await write('What is it called?', private('9001'));
        await bench.sent(1);
        expect(bench.settings['allow_from'], ['eve']);
        expect(at('direct:9001')!.id, id);
        expect(at('stranger:9001'), isNull);
        expect(stored('old_people'), isNull);
        // And the app asks whether that is the owner, whose name is known now.
        final question = bench.hub.requests.single;
        expect((question.senderId, question.isAnswered), ('eve', true));
        expect(question.mayBeOwner, isTrue);
        expect(bench.view.unclaimed, ['eve']);
        expect(bench.view.names, {'eve': 'Name of eve'});
      });
    }

    test('the only one is let in while nothing can go out yet', () async {
      wasOpen(chats: ['9001', 'g']);
      await open(rules: {'dm_policy': 'open'});
      bench.channel.isPrivate = (_) async => false;
      await bench.hub.suspend();
      bench.channel.waiting.add(message('Hi', private('9001')));
      phone.host.wakes.wake();
      await bench.sent(1);
      expect(bench.settings['allow_from'], ['eve']);
    });

    test('of several each is offered, and nobody let in', () async {
      wasOpen(chats: ['9001', '9002']);
      await hadChat('9002');
      await open(rules: {'dm_policy': 'open'});
      expect(bench.view.unclaimed, isEmpty);
      var changes = 0;
      bench.hub.changes.listen((_) => changes++);
      await write('Hi', private('9001'));
      await bench.sent(1);
      expect(bench.settings['allow_from'], isNull);
      expect(at('stranger:9001'), isNotNull);
      expect(bench.view.unclaimed, ['eve']);
      expect(changes, greaterThan(0));
      await bench.crash();
      // Now nobody else is left, and still it can be one or the other.
      await write('Hi', private('9002'), from: 'joe');
      await bench.sent(2);
      expect(bench.settings['allow_from'], isNull);
      expect(bench.view.unclaimed, ['eve', 'joe']);
      expect(bench.view.names.keys, ['eve', 'joe']);

      await bench.hub.configure(
        'telegram',
        settings: {
          'owners': ['joe'],
        },
      );
      expect(bench.view.unclaimed, isEmpty);
      expect(stored('old_people'), isNull);
      await write('What is it called?', private('9002'), from: 'joe');
      await bench.sent(3);
      expect(phone.model.requests.last.messages, hasLength(2));
    });

    test('that are known already are offered from the beginning', () async {
      wasOpen(people: ['100', '200']);
      phone.runtime.storage.write(
        'channels.telegram.names',
        '{"100":"Ana","300":"Joe"}',
      );
      await open(
        rules: {
          'allow_from': ['1'],
        },
      );
      expect(bench.view.unclaimed, ['1', '100', '200']);
      expect(bench.view.names, {'100': 'Ana'});
      await bench.hub.configure('telegram', settings: {'show_progress': false});
      expect(bench.view.names, {'100': 'Ana'}, reason: 'they are still asked');
      await bench.hub.configure('telegram', settings: {'owners': <String>[]});
      expect(bench.view.unclaimed, isEmpty);
      expect(bench.view.names, isEmpty);
    });

    test('nobody is let in while the others cannot be asked about', () async {
      wasOpen(chats: ['9001', '9002']);
      await open(rules: {'dm_policy': 'open'});
      bench.channel.isPrivate = (_) async =>
          throw const ChannelProblem.passing('The service is down');
      await write('Hi', private('9001'));
      await bench.sent(1);
      expect(bench.settings['allow_from'], isNull);
      expect(bench.view.unclaimed, isEmpty);
      expect(at('stranger:9001'), isNotNull);

      bench.channel.isPrivate = (_) async => false;
      await write('Hi', private('9001'));
      await bench.sent(2);
      expect(bench.settings['allow_from'], ['eve']);
      expect(at('direct:9001'), isNotNull);
    });

    test('messages keep their order while it is found out', () async {
      wasOpen(chats: ['9001', 'g']);
      await open(rules: {'dm_policy': 'open'});
      final answer = Completer<bool>();
      bench.channel.isPrivate = (_) => answer.future;
      final first = write('One', private('9001'));
      final second = write('Two', private('9001'));
      await pumpEventQueue();
      answer.complete(false);
      await Future.wait([first, second]);
      await bench.sent(1);
      expect(
        phone.model.requests.single.messages.single.text,
        endsWith('One\nTwo'),
      );
    });

    test('neither a bot nor somebody the owner has turned down', () async {
      wasOpen(people: ['joe'], chats: ['9001', '9002']);
      await open();
      await write('Hi', private('9001'), isBot: true);
      await write('Hi', private('9001'), from: 'bot');
      expect(stored('old_people'), contains('9001'));
      await write('Hi', private('5'));
      await write('Hi', private('6'), from: 'joe');
      for (final request in bench.hub.requests) {
        await bench.hub.decide(request.id, allow: false);
      }
      expect(bench.view.unclaimed, isEmpty);
      await write('Hi', private('9001'));
      expect(bench.view.unclaimed, isEmpty);
      expect(bench.settings['allow_from'], isNull);
    });

    test('nobody where the owner has decided who may write', () async {
      wasOpen(chats: ['9001']);
      await open(rules: {'dm_policy': 'allowlist'});
      await write('Hi', private('9001'));
      expect(bench.settings['allow_from'], isNull);
      expect(bench.view.unclaimed, isEmpty);
      expect(phone.model.requests, isEmpty);
    });

    test('of another account they are nobody', () async {
      wasOpen(people: ['100'], chats: ['9001']);
      hadGroups(['g']);
      await open();
      expect(bench.view.unclaimed, ['100']);
      bench.channel.account = const ChannelAccount(id: 'other', name: '@other');
      await bench.hub.configure('telegram', secrets: {'token': 'other'});
      expect(bench.view.unclaimed, isEmpty);
      expect(stored('old_people'), isNull);
      expect(stored('old_groups'), isNull);
    });
  });
}
