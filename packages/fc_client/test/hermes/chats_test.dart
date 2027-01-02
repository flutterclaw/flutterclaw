import 'dart:convert';

import 'package:fc_client/src/api/chat.dart';
import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/machine.dart';
import 'package:fc_client/src/api/trouble.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import 'support/fake_hermes.dart';
import 'support/rig.dart';

ChatRef ref(String id, [String agent = 'default']) =>
    ChatRef(machineId: 'm1', agentId: agent, chatId: id);

Future<(ChatFeed, List<ChatFeedState>)> open(
  Rig rig, [
  ChatFilter filter = const ChatFilter(),
]) async {
  final feed = rig.machine.chats(filter);
  addTearDown(feed.close);
  final states = <ChatFeedState>[];
  final subscription = feed.state.changes.listen(states.add);
  addTearDown(subscription.cancel);
  await until(() => !feed.state.value.isLoading);
  await settle();
  return (feed, states);
}

List<String> ids(ChatFeed feed) => [
  for (final chat in feed.state.value.chats) chat.ref.chatId,
];

FakeHermes server() => FakeHermes()
  ..addSession('old', title: 'Old', at: 10)
  ..addSession('new', title: 'New', preview: '**Bold** [a](http://x)', at: 30)
  ..addSession('pin', title: 'Pinned', at: 5, pinned: true)
  ..addSession('job', title: 'Job', at: 40, source: 'cron');

void main() {
  test('lists pinned first, then by time, without routines', () async {
    final rig = Rig(server: server());
    await rig.connect();
    final (feed, _) = await open(rig);

    expect(ids(feed), ['pin', 'new', 'old']);
    final row = feed.state.value.chats[1];
    expect(row.preview, 'Bold a');
    expect(row.origin, ChatOrigin.app);
    expect(feed.state.value.isFromCache, isFalse);
    expect(feed.state.value.hasMore, isFalse);
  });

  test('nothing is loaded for a list nobody looks at', () async {
    final rig = Rig(server: server());
    await rig.connect();
    final feed = rig.machine.chats(const ChatFilter());
    addTearDown(feed.close);
    await settle();

    expect(rig.server.paths, isNot(contains('GET /api/profiles/sessions')));
  });

  test('routines are listed when asked for', () async {
    final rig = Rig(server: server());
    await rig.connect();
    final (feed, _) = await open(
      rig,
      const ChatFilter(origins: {ChatOrigin.routine}),
    );

    expect(ids(feed), ['job']);
  });

  test('pages with load more', () async {
    final fake = FakeHermes();
    for (var i = 0; i < 45; i++) {
      fake.addSession('s$i', at: 100 + i);
    }
    final rig = Rig(server: fake);
    await rig.connect();
    final (feed, _) = await open(rig);
    expect(ids(feed), hasLength(40));
    expect(feed.state.value.hasMore, isTrue);

    await feed.loadMore();

    expect(ids(feed), hasLength(45));
    expect(feed.state.value.hasMore, isFalse);
  });

  test('no chat is skipped when others have left the list', () async {
    final fake = FakeHermes();
    for (var i = 0; i < 90; i++) {
      fake.addSession('s$i', at: 1000 - i);
    }
    final rig = Rig(server: fake);
    await rig.connect();
    final (feed, _) = await open(rig);

    await rig.machine.delete(ref('s3'));
    await rig.machine.setArchived(ref('s4'), archived: true);
    fake.sessions.remove('s5');
    fake.sessionsChanged(deleted: ['s5']);
    await settle();
    await feed.loadMore();
    await rig.machine.delete(ref('s50'));
    await feed.loadMore();

    expect(ids(feed), [
      for (var i = 0; i < 90; i++)
        if (!{3, 4, 5, 50}.contains(i)) 's$i',
    ]);
    expect(feed.state.value.hasMore, isFalse);
  });

  test('a chat that is missing in a page keeps what was not sent', () async {
    final rig = Rig(server: server());
    rig.memory.saveChats('m1', [
      ChatSummary(ref: ref('elsewhere'), lastActiveAt: DateTime.utc(2030)),
    ]);
    await rig.connect();
    final (feed, _) = await open(rig);

    expect(ids(feed), isNot(contains('elsewhere')));
    expect(rig.memory.rows, isNot(contains(ref('elsewhere'))));
    expect(rig.memory.forgotten, isEmpty);
  });

  test('a chat the server does not keep yet keeps its first message', () async {
    final rig = Rig(server: server());
    await rig.connect();
    await open(rig);
    rig.outbox.add(
      ref('fresh'),
      const ChatMessage(text: 'hi'),
      mode: SendMode.now,
    );

    rig.server.sessionsChanged(ids: ['fresh']);
    await until(() => rig.server.paths.contains('GET /api/sessions/fresh'));
    await settle();

    expect(rig.memory.forgotten, isEmpty);
  });

  test('shows what is remembered before the server answers', () async {
    final rig = Rig(server: server());
    rig.memory.saveChats('m1', [ChatSummary(ref: ref('old'), title: 'Old')]);

    final feed = rig.machine.chats(const ChatFilter());
    addTearDown(feed.close);
    addTearDown(rig.machine.close);

    expect(ids(feed), ['old']);
    expect(feed.state.value.isFromCache, isTrue);
  });

  test('a failed turn is known until the next message', () async {
    final rig = Rig(server: server());
    await rig.connect();
    final (feed, _) = await open(rig);
    DateTime? failedAt() => feed.state.value.chats
        .firstWhere((chat) => chat.ref.chatId == 'old')
        .failedAt;
    Future<void> read(int at) async {
      final before = rig.server.paths.length;
      rig.server.sessions['old']!['last_active'] = at;
      rig.server.sessionsChanged(ids: ['old']);
      await until(() => rig.server.paths.length > before);
      await settle();
    }

    expect(failedAt(), isNull);
    rig.server.publish('old', 'message.complete', {
      'text': '',
      'status': 'error',
    });
    await settle();
    final failure = failedAt();
    expect(failure, isNotNull);
    expect(rig.memory.rows[ref('old')]!.failedAt, failure);

    // The server only now tells of the message that led to it.
    await read(50);
    expect(failedAt(), failure);
    await read(60);
    expect(failedAt(), isNull);

    rig.server.publish('old', 'message.complete', {
      'text': '',
      'status': 'error',
    });
    await settle();
    expect(failedAt(), isNotNull);
    rig.server.publish('old', 'message.complete', {
      'text': 'There you are',
      'status': 'complete',
    });
    await settle();
    expect(failedAt(), isNull);
  });

  test('a turn that failed before the chat was listed', () async {
    final rig = Rig(server: server());
    await rig.connect();
    rig.server.publish('old', 'message.complete', {
      'text': '',
      'status': 'error',
    });
    await settle();
    final (feed, _) = await open(rig);
    expect(
      [
        for (final chat in feed.state.value.chats)
          if (chat.failedAt != null) chat.ref.chatId,
      ],
      ['old'],
    );
  });

  test('a changed chat updates its row only', () async {
    final rig = Rig(server: server());
    await rig.connect();
    final (feed, states) = await open(rig);
    final before = feed.state.value.chats;
    states.clear();
    final lists = rig.server.paths
        .where((path) => path == 'GET /api/profiles/sessions')
        .length;

    rig.server.sessions['old']!['title'] = 'Renamed elsewhere';
    rig.server.sessionsChanged(ids: ['old']);
    await until(() => states.isNotEmpty);
    await settle();

    final after = feed.state.value.chats;
    expect(after.map((c) => c.ref.chatId), ['pin', 'new', 'old']);
    expect(after[2].title, 'Renamed elsewhere');
    expect(identical(after[0], before[0]), isTrue);
    expect(identical(after[1], before[1]), isTrue);
    expect(states, hasLength(1));
    expect(
      rig.server.paths.where((path) => path == 'GET /api/profiles/sessions'),
      hasLength(lists),
    );
  });

  test('a change that changes nothing tells nobody', () async {
    final rig = Rig(server: server());
    await rig.connect();
    final (_, states) = await open(rig);
    states.clear();

    rig.server.sessionsChanged(ids: ['old']);
    await until(() => rig.server.paths.contains('GET /api/sessions/old'));
    await settle();

    expect(states, isEmpty);
  });

  test('a deleted chat leaves the list and the memory', () async {
    final rig = Rig(server: server());
    await rig.connect();
    final (feed, _) = await open(rig);

    rig.server.sessions.remove('old');
    rig.server.sessionsChanged(deleted: ['old']);
    await settle();

    expect(ids(feed), ['pin', 'new']);
    expect(rig.memory.forgotten, contains(ref('old')));
  });

  test('a full refresh reads the list again', () async {
    final rig = Rig(server: server());
    await rig.connect();
    final (feed, _) = await open(rig);

    rig.server.addSession('other', at: 50);
    rig.server.sessionsChanged(fullRefresh: true);
    await until(() => ids(feed).contains('other'));

    expect(ids(feed), ['pin', 'other', 'new', 'old']);
  });

  test('rows show who works and who waits', () async {
    final fake = server()..running.add('old');
    fake.live['default'] = [
      {'session_key': 'old', 'id': 'live-1', 'status': 'waiting'},
      {'session_key': 'new', 'id': 'live-2', 'status': 'working'},
    ];
    fake.prompts['old'] = [
      {'kind': 'approval', 'prompt_id': 'p1', 'command': 'rm -rf build'},
    ];
    final rig = Rig(server: fake);
    await rig.connect();
    final (feed, _) = await open(rig);
    await settle();

    final rows = {for (final c in feed.state.value.chats) c.ref.chatId: c};
    expect(rows['old']!.needsAnswer, isTrue);
    expect(rows['old']!.isRunning, isTrue);
    expect(rows['new']!.isRunning, isTrue);
    expect(rows['new']!.needsAnswer, isFalse);
    expect(rows['pin']!.isRunning, isFalse);
  });

  test('a rename shows at once and stays', () async {
    final rig = Rig(server: server());
    await rig.connect();
    final (feed, states) = await open(rig);
    states.clear();

    final done = rig.machine.rename(ref('old'), 'Better');
    expect(
      feed.state.value.chats.singleWhere((c) => c.ref == ref('old')).title,
      'Better',
    );
    await done;
    await settle();

    expect(rig.server.sessions['old']!['title'], 'Better');
    expect(rig.memory.rows[ref('old')]!.title, 'Better');
  });

  test('a refused change is taken back', () async {
    final rig = Rig(server: server());
    rig.server.routes['PATCH /api/sessions/old'] = (_) =>
        HttpReply.json({'detail': 'no'}, status: 403);
    await rig.connect();
    final (feed, _) = await open(rig);

    await expectLater(
      rig.machine.setPinned(ref('old'), pinned: true),
      throwsA(
        isA<Trouble>().having((t) => t.kind, 'kind', TroubleKind.notAllowed),
      ),
    );

    expect(ids(feed), ['pin', 'new', 'old']);
    expect(feed.state.value.chats.last.isPinned, isFalse);
  });

  test('archiving moves a chat to the other list', () async {
    final rig = Rig(server: server());
    await rig.connect();
    final (feed, _) = await open(rig);
    final (archive, _) = await open(rig, const ChatFilter(archived: true));

    await rig.machine.setArchived(ref('new'), archived: true);
    await settle();

    expect(ids(feed), ['pin', 'old']);
    expect(ids(archive), ['new']);
  });

  test(
    'a chat comes back when the server takes it out of the archive',
    () async {
      final rig = Rig(server: server());
      rig.server.sessions['new']!['archived'] = true;
      await rig.connect();
      final (feed, _) = await open(rig);
      final (archive, _) = await open(rig, const ChatFilter(archived: true));
      expect(ids(feed), ['pin', 'old']);
      expect(ids(archive), ['new']);

      rig.server.sessions['new']!['archived'] = false;
      rig.server.sessionsChanged(ids: ['new']);
      await until(() => ids(archive).isEmpty);

      expect(ids(feed), ['pin', 'new', 'old']);
    },
  );

  test('delete removes the chat everywhere', () async {
    final rig = Rig(server: server());
    await rig.connect();
    final (feed, _) = await open(rig);

    await rig.machine.delete(ref('old'));

    expect(ids(feed), ['pin', 'new']);
    expect(rig.server.sessions, isNot(contains('old')));
    expect(rig.memory.forgotten, contains(ref('old')));
  });

  test('search shows the passage that matched', () async {
    final rig = Rig(server: server());
    await rig.connect();
    final (feed, _) = await open(rig, const ChatFilter(query: 'pinned'));

    expect(ids(feed), ['pin']);
    expect(feed.state.value.chats.single.preview, 'found pinned');
  });

  test('a failed load says why and keeps what is there', () async {
    final rig = Rig(server: server());
    await rig.connect();
    final (feed, _) = await open(rig);
    rig.server.routes['GET /api/profiles/sessions'] = (_) =>
        HttpReply.json({'detail': 'broken'}, status: 500);

    await feed.refresh();

    expect(feed.state.value.trouble?.kind, TroubleKind.broken);
    expect(ids(feed), ['pin', 'new', 'old']);
    expect(feed.state.value.isLoading, isFalse);
  });

  test('a chat that only the phone knows is in the list', () async {
    final rig = Rig(server: server());
    await rig.connect();
    final (feed, _) = await open(rig);

    rig.outbox.unbornChats.value = [ref('new:1')];
    await settle();

    expect(ids(feed), contains('new:1'));
  });

  test('a chat known to both is listed once', () async {
    final rig = Rig(server: server());
    await rig.connect();
    final (feed, _) = await open(rig);

    rig.outbox.unbornChats.value = [ref('old')];
    await settle();

    expect(ids(feed), ['pin', 'new', 'old']);
  });

  test('export gives the file of the server', () async {
    final rig = Rig(server: server());
    rig.server.methods['session.export'] = (_) => {
      'filename': 'old.json',
      'content': '{}',
    };
    await rig.connect();

    final file = await rig.machine.export(ref('old'));

    expect(file.fileName, 'old.json');
    expect(file.content, '{}');
  });

  test('an export has the tools of the agent only when asked', () async {
    final rig = Rig(server: server());
    rig.server.methods['session.export'] = (_) => {
      'filename': 'hermes_session_old.json',
      'content': jsonEncode({
        'title': 'Rome / May',
        'model': 'fast-1',
        'messages': [
          {'role': 'user', 'content': 'Which train?'},
          {
            'role': 'assistant',
            'content': '',
            'tool_calls': [
              {
                'id': 'c1',
                'function': {'name': 'lookup', 'arguments': '{"to":"Rome"}'},
              },
            ],
          },
          {'role': 'tool', 'tool_call_id': 'c1', 'content': 'found ' * 400},
          {'role': 'user', 'content': 'the summary', 'row_kind': 'compaction'},
          {'role': 'assistant', 'content': 'The one at nine.'},
        ],
      }),
    };
    await rig.connect();

    final said = await rig.machine.export(ref('old'));
    expect(said.fileName, 'Rome-May.md');
    expect(
      said.content,
      '# Rome / May\n\n## You\n\nWhich train?\n\n## Agent\n\n'
      'The one at nine.\n',
    );

    final full = await rig.machine.export(ref('old'), withWork: true);
    expect(full.content, contains('Model: fast-1'));
    expect(full.content, contains('### Tool: lookup'));
    expect(full.content, contains('{"to":"Rome"}'));
    expect(full.content, contains('### Result of lookup'));
    expect(full.content, contains('more characters)'));
    expect(full.content.length, lessThan(1200));
  });

  test('a rename of a chat that does not exist yet is refused', () async {
    final rig = Rig(server: server());
    await rig.connect();

    await expectLater(
      rig.machine.rename(ref('new:1'), 'x'),
      throwsA(isA<Trouble>()),
    );
  });

  test('the machine says what it can do', () async {
    final rig = Rig(server: server());
    await rig.connect();

    final info = rig.machine.info.value;
    expect(info.name, 'Test phone');
    expect(info.version, '0.21.0');
    expect(info.can(Ability.pinChat), isTrue);
    expect(rig.machine.link.value, isA<LinkUp>());
  });

  test('an older server can do less', () async {
    final rig = Rig(server: FakeHermes(isCanonical: false));
    await rig.connect();

    final info = rig.machine.info.value;
    expect(info.can(Ability.pinChat), isFalse);
    expect(info.can(Ability.renameChat), isTrue);
  });

  test('an open chat knows its row without any list', () async {
    final fake = server()
      ..addSession('far', title: 'Far', at: 7, source: 'telegram');
    fake.sessions['far']!['archived'] = true;
    final rig = Rig(server: fake);
    await rig.connect();
    final chat = rig.machine.openChat('default', 'far');
    addTearDown(chat.close);
    await until(() => chat.details.value.summary != null);
    final row = chat.details.value.summary!;
    expect(row.origin, ChatOrigin.channel);
    expect(row.channel, 'telegram');
    expect(row.isArchived, isTrue);
    expect(row.lastActiveAt, isNotNull);
    expect(rig.server.paths, isNot(contains('GET /api/profiles/sessions')));

    final done = rig.machine.setArchived(ref('far'), archived: false);
    await until(() => !chat.details.value.summary!.isArchived);
    await done;
  });

  test('one of the known chats proves which server this is', () async {
    final rig = Rig(server: server());
    await rig.connect();
    expect(await rig.machine.hasAnyOf([ref('gone'), ref('old')]), isTrue);
    expect(await rig.machine.hasAnyOf([ref('gone')]), isFalse);
    expect(await rig.machine.hasAnyOf(const []), isNull);
  });
}
