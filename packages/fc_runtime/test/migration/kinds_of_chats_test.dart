import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'legacy_home.dart';
import 'support.dart';

/// Whose a conversation of version 1 was, and what goes on in it.
void main() {
  late UpdatedPhone phone;
  late LegacyHome old;

  setUp(() {
    phone = UpdatedPhone();
    old = phone.legacy;
  });

  const job = {
    'id': 'word',
    'name': 'Word',
    'task': 'Tell me a word',
    'cron_expression': '0 9 * * *',
    'enabled': true,
    'created_at': '2026-03-01T08:00:00.000Z',
  };

  group('/new as the last thing in a messenger', () {
    const place = 'agent:default:telegram:direct:777';
    late LocalRuntime runtime;

    Future<void> update() async {
      old
        ..config({
          'model_list': [
            {
              'model_name': 'Gemini Flash',
              'model': 'gemini-3.8-flash',
              'provider': 'google',
            },
          ],
          'provider_credentials': {
            'google': {'api_key': old.secret('google', 'key-of-a-test')},
          },
          'channels': {
            'telegram': {
              'enabled': true,
              'token': 'token-of-a-test',
              'dm_policy': 'pairing',
              'allow_from': ['777'],
            },
          },
        })
        ..writeJson('workspace/cron/jobs.json', [job])
        ..transcript(
          'telegram:777',
          id: 'before',
        ).user('What nobody should hear again');
      // `reset` keeps the model and nothing else.
      final after = old.transcript(
        'telegram:777',
        id: 'after',
        at: DateTime.utc(2026, 6),
      );
      old.index([
        {
          ...after.entry('telegram:777', model: 'Gemini Flash'),
          'totalTokens': 0,
          'inputTokens': 0,
          'outputTokens': 0,
        },
      ]);
      runtime = await phone.update();
    }

    test('the next message begins anew, with the same model', () async {
      await update();
      final live = runtime.sessions.findByKey(place)!;
      expect(live.messageCount, 0);
      expect(live.endedAt, isNull);
      expect('${live.model}', endsWith('/gemini-3.8-flash'));
      final before = runtime.sessions.search('nobody').single.session;
      expect(before.endedAt, isNotNull);
      expect(runtime.sessions.resolve(before.id), live.id);

      phone.model.says('Hello.');
      await ask(runtime, live.id, 'Hello again');
      expect(
        textsOf(phone.model.requests.last.messages).join('\n'),
        allOf(contains('Hello again'), isNot(contains('nobody should hear'))),
      );
    });

    test('results go on arriving there', () async {
      await update();
      final chat = runtime.cron.find('word')!.deliver!;
      expect((chat.channel, chat.chatId), ('telegram', '777'));
    });

    test('the empty chat is not counted as one', () async {
      await update();
      expect(phone.report.counts.chats, 1);
    });
  });

  group('a task that /bg started in a messenger', () {
    const background = 'telegram:777_bg_1772323200000';

    Future<LocalRuntime> updateWith(List<String> keys, JsonMap telegram) {
      old
        ..config({
          'channels': {
            'telegram': {
              'enabled': true,
              'token': 'token-of-a-test',
              ...telegram,
            },
          },
        })
        ..writeJson('workspace/cron/jobs.json', [job])
        ..index([
          for (final key in keys)
            (old.transcript(
              key,
              channelType: key == 'telegram:777' ? null : 'system',
            )..user('In $key')).entry(key),
        ]);
      return phone.update();
    }

    test('is one of a helper, and nobody on the messenger', () async {
      final runtime = await updateWith(
        ['telegram:777', background],
        {'dm_policy': 'open', 'allow_from': <String>[]},
      );
      final chat = runtime.sessions.findByKey(
        'agent:default:telegram:direct:777',
      )!;
      final helper = runtime.sessions.search('"$background"').single.session;
      expect(helper.source, SessionSource.subagent);
      expect((helper.key, helper.chatId, helper.chatType), (null, null, null));
      expect(helper.parentId, chat.id);
      expect(sessionsOf(runtime), hasLength(2));
      // The only one who wrote is let in, and gets the results.
      expect(runtime.config.value('channels.telegram.allow_from'), ['777']);
      expect(runtime.storage.read('channels.telegram.old_people'), isNull);
      expect(runtime.cron.find('word')!.deliver?.chatId, '777');
    });

    test('counts in no group, and belongs to the agent of its chat', () async {
      const agent = '22222222-aaaa-4bbb-8ccc-000000000002';
      old.config({
        'agent_profiles': [
          {'id': 'a1', 'name': 'Luna', 'workspace_path': 'workspace'},
          {'id': agent, 'name': 'Chef', 'workspace_path': 'agents/$agent'},
        ],
        'active_agent_id': 'a1',
        'channels': {
          'telegram': {'enabled': true, 'token': 'token-of-a-test'},
        },
      });
      const keys = [
        'telegram:-100_bg_1772323200000',
        'webchat:${agent}_bg_1772323200001',
        'telegram:777_bg_1772323200002_fork_1772323200003',
      ];
      for (final key in keys) {
        old.transcript(key, channelType: 'system').user('Hi');
      }
      final runtime = await phone.update();
      expect(
        {for (final it in sessionsOf(runtime)) (it.source, it.agentId)},
        {(SessionSource.subagent, 'default'), (SessionSource.subagent, 'chef')},
      );
      expect(
        runtime.config.value('channels.telegram.groups'),
        anyOf(isNull, isEmpty),
      );
      expect(runtime.storage.read('channels.telegram.old_people'), isNull);
    });
  });

  test('a program goes on in the conversation it named', () async {
    // Version 1 took any name.
    const byName = {
      'webhook:default': 'webhook',
      'n8n-orders': 'webhook',
      'orders:4711': 'webhook',
      'shop/orders': 'webhook',
      'mybot:42': 'mybot',
    };
    const others = {
      'webchat:default': 'webchat',
      'automation:r1': 'system',
      'heartbeat:main': 'system',
      'notes': 'webchat',
    };
    old.index([
      for (final MapEntry(key: key, value: channel) in {
        ...byName,
        ...others,
      }.entries)
        (old.transcript(key, channelType: channel)..user('In $key')).entry(key),
    ]);
    final runtime = await phone.update();
    for (final name in byName.keys) {
      final id = runtime.storage.read('api.alias.\ndefault\n$name');
      expect(transcriptOf(runtime, id!), ['user: In $name']);
      expect(runtime.sessions.find(id)!.source, SessionSource.api);
    }
    for (final name in others.keys) {
      expect(runtime.storage.read('api.alias.\ndefault\n$name'), isNull);
    }
  });

  group('a conversation that a program named like a chat on Telegram', () {
    const user = 'telegram:777';
    const other = 'telegram:4711';

    /// Everybody could write to the bot, unless there were people [letIn] by a
    /// code. Those in [started] have pressed Start, which it got as a message.
    Future<LocalRuntime> updateWith(
      Map<String, String> channelTypes, {
      Set<String> started = const {},
      List<String> letIn = const [],
    }) {
      old
        ..config({
          'channels': {
            'telegram': {
              'enabled': true,
              'token': 'token-of-a-test',
              'dm_policy': letIn.isEmpty ? 'open' : 'pairing',
              'allow_from': <String>[],
            },
          },
        })
        ..writeJson('credentials/telegram-allowFrom.json', [
          for (final id in letIn) {'id': id, 'name': 'Name of $id'},
        ])
        ..writeJson('workspace/cron/jobs.json', [job]);
      final chats = <JsonMap>[];
      for (final MapEntry(key: key, value: channel) in channelTypes.entries) {
        final chat = old.transcript(key, channelType: channel);
        if (started.contains(key)) chat.user('/start');
        chat.user('In $key');
        chats.add(chat.entry(key));
      }
      old.index(chats);
      return phone.update();
    }

    SessionRecord? chatOf(LocalRuntime runtime, String key) => runtime.sessions
        .findByKey('agent:default:telegram:direct:${key.split(':').last}');

    String? aliasOf(LocalRuntime runtime, String key) =>
        runtime.storage.read('api.alias.\ndefault\n$key');

    test('goes on for the program, and is no second person', () async {
      final runtime = await updateWith(
        {user: 'telegram', other: 'webhook'},
        started: {user},
      );
      expect(runtime.config.value('channels.telegram.allow_from'), ['777']);
      expect(runtime.storage.read('channels.telegram.old_people'), isNull);
      expect(runtime.cron.find('word')!.deliver?.chatId, '777');
      expect(aliasOf(runtime, other), chatOf(runtime, other)!.id);
      expect(transcriptOf(runtime, aliasOf(runtime, other)!), [
        'user: In $other',
      ]);
      expect(aliasOf(runtime, user), isNull);
    });

    test('can be the one of the user', () async {
      final runtime = await updateWith({user: 'webhook'});
      final chat = chatOf(runtime, user)!;
      expect((chat.source, chat.chatId), ('telegram', '777'));
      expect(runtime.config.value('channels.telegram.allow_from'), ['777']);
      expect(runtime.cron.find('word')!.deliver?.chatId, '777');
      expect(aliasOf(runtime, user), chat.id);
    });

    test('lets nobody else pass for the user who was there too', () async {
      final runtime = await updateWith(
        {user: 'webhook', other: 'telegram'},
        started: {user, other},
      );
      expect(runtime.config.value('channels.telegram.allow_from'), isNull);
      expect(
        tryDecodeJsonObject(
          runtime.storage.read('channels.telegram.old_people'),
        ),
        containsPair('people', unorderedEquals(['777', '4711'])),
      );
      expect(runtime.cron.find('word')!.deliver, isNull);
    });

    test('is with somebody if version 1 had let them in', () async {
      // Its answer to their Start was a code, and it did not store any of that.
      final runtime = await updateWith(
        {user: 'webhook', other: 'telegram'},
        letIn: ['777', '4711'],
      );
      expect(runtime.config.value('channels.telegram.allow_from'), [
        '4711',
        '777',
      ]);
      expect(runtime.cron.find('word')!.deliver, isNull);
      expect(aliasOf(runtime, user), chatOf(runtime, user)!.id);
    });
  });

  test('what an agent gave another to do is no chat of the user', () async {
    old
      ..config({
        'agent_profiles': [
          {'id': 'a1', 'name': 'Luna', 'workspace_path': 'workspace'},
          {'id': 'a2', 'name': 'Chef', 'workspace_path': 'agents/a2'},
        ],
        'active_agent_id': 'a1',
      })
      ..transcript('agent:a2:1f2e3d4c', channelType: 'system').user('Cook')
      ..transcript('agent:a1:a2', channelType: 'inter_agent').user('Hello');
    final runtime = await phone.update();
    expect(
      {
        for (final it in sessionsOf(runtime))
          (it.preview, it.source, it.agentId),
      },
      {
        ('Cook', SessionSource.subagent, 'chef'),
        ('Hello', SessionSource.subagent, 'default'),
      },
    );
  });

  test('what a chat has used and cost is still known', () async {
    final chat = old.transcript('webchat:default')..user('Hi');
    old.index([
      {
        ...chat.entry('webchat:default'),
        'cacheReadTokens': 300,
        'cacheWriteTokens': 40,
        'totalCostUsd': 0.42,
      },
    ]);
    final runtime = await phone.update();
    final session = sessionsOf(runtime).single;
    final usage = session.usage;
    expect(
      (usage.input, usage.output, usage.cacheRead, usage.cacheWrite),
      (1000, 200, 300, 40),
    );
    expect(session.costUsd, 0.42);
    // The days on which that was are not known.
    expect(runtime.usage.daily(since: DateTime.utc(2026)), isEmpty);
  });
}
