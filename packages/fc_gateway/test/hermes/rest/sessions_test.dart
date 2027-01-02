import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'rest_routes.dart';

void main() {
  late Rest rest;
  late SessionRecord session;

  setUp(() async {
    rest = await Rest.open();
    session = await rest.phone.newSession();
    rest.phone.model.says('Sure, boil the water.');
    await rest.phone.ask('How do I make tea?', sessionId: session.id);
    session = rest.phone.runtime.sessions.find(session.id)!;
  });

  Future<JsonMap> row() => rest.get('/api/sessions/${session.id}');

  test('Desktop may ask for as many chats of all agents as it does', () async {
    final page = {'limit': '200', 'offset': '0', 'archived': 'exclude'};
    expect(
      (await rest.get('/api/profiles/sessions', query: page))['limit'],
      200,
    );
    final tooMany = {'limit': '501'};
    for (final (path, query) in [
      ('/api/profiles/sessions', tooMany),
      ('/api/sessions', page),
    ]) {
      expect((await rest.send('GET', path, query: query)).status, 422);
    }
  });

  test('a list of none tells only how many there are', () async {
    final none = await rest.get('/api/sessions', query: {'limit': '0'});
    expect([none['sessions'], none['total']], [isEmpty, 1]);
  });

  test('are listed with the columns of Hermes and no path', () async {
    final list = await rest.get('/api/sessions');
    expect(list['total'], 1);
    final first = (list['sessions']! as List<Object?>).single! as JsonMap;
    expect(first['id'], session.id);
    expect(first['cwd'], startsWith('/workspace'));
    expect(first['profile'], 'default');
    expect(first['runtime_revision'], session.revision);
    expect(
      Rest.text(await rest.send('GET', '/api/sessions')),
      isNot(contains(rest.phone.home)),
    );
  });

  test('say when the last turn failed', () async {
    expect((await row())['last_turn_failed_at'], isNull);
    rest.phone.model.fails(LlmFailure.auth);
    await rest.phone.ask('And coffee?', sessionId: session.id);
    final failedAt = rest.phone.runtime.sessions.find(session.id)!.failedAt;
    expect(failedAt, isNotNull);
    expect((await row())['last_turn_failed_at'], failedAt!.epochSeconds);
  });

  test('say whether a turn runs', () async {
    expect((await row())['is_running'], isFalse);
    final gate = rest.phone.model.waits();
    final answer = rest.phone.ask('And coffee?', sessionId: session.id);
    await gate.reached;
    expect((await row())['is_running'], isTrue);
    gate.open();
    await answer;
    expect((await row())['is_running'], isFalse);
  });

  test('an unchanged list answers 304', () async {
    final first = await rest.send('GET', '/api/sessions');
    final again = await rest.send(
      'GET',
      '/api/sessions',
      headers: {'if-none-match': first.headers['etag']!},
    );
    expect(again.status, 304);
    expect(again.body, isEmpty);
  });

  test('messages come as the latest page', () async {
    final page = await rest.get('/api/sessions/${session.id}/messages');
    final messages = (page['messages']! as List<Object?>).cast<JsonMap>();
    expect(messages.map((m) => m['role']), ['user', 'assistant']);
    expect(page['pagination'], containsPair('order', 'latest'));
    final one = await rest.get(
      '/api/sessions/${session.id}/messages',
      query: {'limit': '1', 'order': 'latest'},
    );
    final pagination = one['pagination']! as JsonMap;
    expect(pagination['has_more'], isTrue);
    final older = await rest.get(
      '/api/sessions/${session.id}/messages',
      query: {
        'limit': '1',
        'before_cursor': pagination['next_cursor']! as String,
      },
    );
    expect(
      (older['messages']! as List<Object?>).single,
      containsPair('role', 'user'),
    );
    final id = messages.first['id'];
    final single = await rest.get('/api/sessions/${session.id}/messages/$id');
    expect(single['message'], containsPair('id', id));
    // A row has all its columns, with numbers for flags.
    expect(messages.first, containsPair('session_id', session.id));
    expect(messages.first, containsPair('tool_calls', null));
    expect(messages.first, containsPair('active', 1));
    final whole = await rest.get('/api/sessions/${session.id}');
    expect((whole['archived'], whole['pinned']), (0, 0));
  });

  test('a long result of a tool can be asked for later', () async {
    rest.phone.runtime.tools
      ..register(
        FakeTool(
          'look',
          handler: (_, _) async => ToolResult(text: 'found ' * 1000),
        ),
      )
      ..register(
        FakeTool(
          'message_agent',
          handler: (_, _) async => ToolResult(text: 'a card ' * 1000),
        ),
      );
    rest.phone.model
      ..calls('look', const {})
      ..calls('message_agent', const {})
      ..says('There it is.');
    await rest.phone.ask('Look.', sessionId: session.id);
    final path = '/api/sessions/${session.id}/messages';
    Future<Map<String?, JsonMap>> results(Map<String, String> query) async => {
      for (final row in (await rest.get(
        path,
        query: query,
      )).objects('messages'))
        if (row['role'] == 'tool') row.str('tool_name'): row,
    };

    final whole = await results(const {});
    final long = whole['look']!.str('content')!;
    expect(whole['look']!['content_truncated'], isNull);
    final cut = await results(const {'tool_preview_chars': '100'});
    expect(cut['look']!['content'], long.substring(0, 100));
    expect(cut['look']!['content_truncated'], isTrue);
    expect(cut['look']!['content_chars'], long.length);
    expect(cut['look']!['content_bytes'], long.length);
    // Clients make a card of it.
    expect(cut['message_agent'], whole['message_agent']);
    final one = await rest.get('$path/${cut['look']!['id']}');
    expect(one.object('message')!['content'], long);
    final bad = await rest.send(
      'GET',
      path,
      query: {'tool_preview_chars': '0'},
    );
    expect(bad.status, 422);
  });

  test(
    'files are named as clients can read them, wherever a chat is told',
    () async {
      final root = rest.phone.runtime.agents.defaultAgent.workspace;
      await File('$root/tea.png').create(recursive: true);
      rest.phone.model.says('Here it is.\nMEDIA:$root/tea.png');
      await rest.phone.ask('Paint $root/tea.png', sessionId: session.id);
      for (final (path, query) in [
        ('/api/sessions', <String, String>{}),
        ('/api/sessions/${session.id}', <String, String>{}),
        ('/api/sessions/${session.id}/messages', <String, String>{}),
        ('/api/sessions/${session.id}/timeline', <String, String>{}),
        ('/api/sessions/search', {'q': 'tea'}),
        ('/api/profiles/sessions', <String, String>{}),
        ('/api/profiles/sessions/sidebar', <String, String>{}),
      ]) {
        final text = Rest.text(await rest.send('GET', path, query: query));
        expect(text, contains('tea'), reason: path);
        expect(text, isNot(contains(rest.phone.home)), reason: path);
      }
      final page = await rest.get('/api/sessions/${session.id}/messages');
      final last = (page['messages']! as List<Object?>).last! as JsonMap;
      expect(last['content'], endsWith('MEDIA:/workspace/tea.png'));
      final file = await rest.send(
        'GET',
        '/api/fs/read-data-url',
        query: {'path': '/workspace/tea.png'},
      );
      expect(file.status, 200, reason: Rest.text(file));
    },
  );

  test('how an answer ended is said in the words of Hermes', () async {
    rest.phone.model.calls('todo_list', const {}, 'Let me look.');
    rest.phone.model.says('Done.');
    await rest.phone.ask('What is next?', sessionId: session.id);
    final page = await rest.get('/api/sessions/${session.id}/messages');
    expect(
      [
        for (final row in (page['messages']! as List<Object?>).cast<JsonMap>())
          if (row['role'] == 'assistant') row['finish_reason'],
      ],
      ['stop', 'tool_calls', 'stop'],
    );
  });

  test('the timeline lists what was asked', () async {
    final timeline = await rest.get('/api/sessions/${session.id}/timeline');
    final entries = (timeline['entries']! as List<Object?>).cast<JsonMap>();
    expect(entries.single['preview'], 'How do I make tea?');
  });

  test('what a search leaves out takes no place in it', () async {
    final sessions = rest.phone.runtime.sessions;
    Future<String> chat(String title, String text, {String? source}) async {
      final chat = await rest.phone.newSession(
        title: title,
        source: source ?? SessionSource.app,
      );
      rest.phone.model.says(text);
      await rest.phone.ask('Go on', sessionId: chat.id);
      return chat.id;
    }

    final mine = await chat('Trip', 'The hotel is in Madrid, near the park.');
    final old = await chat('Madrid', 'Madrid');
    await chat('Madrid', 'Madrid', source: SessionSource.cron);
    await sessions.mutate(
      SessionMutation(
        sessionId: old,
        requestId: 'archive',
        change: const ChangeListing(isArchived: true),
      ),
      by: Principal.owner,
    );
    Future<List<Object?>> found(Map<String, String> query) async {
      final answer = await rest.get(
        '/api/sessions/search',
        query: {'q': 'madrid', 'limit': '1', ...query},
      );
      return [
        for (final row in (answer['results']! as List<Object?>).cast<JsonMap>())
          row['session_id'],
      ];
    }

    expect(await found({'exclude_sources': 'cron', 'archived': 'exclude'}), [
      mine,
    ]);
    expect(await found({'exclude_sources': 'cron'}), [old]);
    expect(await found({'exclude_sources': 'cron', 'archived': 'only'}), [old]);
    expect(await found({'sources': SessionSource.app, 'limit': '9'}), [
      old,
      mine,
    ]);
  });

  test('search and the slices of the sidebar find it', () async {
    final found = await rest.get('/api/sessions/search', query: {'q': 'water'});
    expect(found['results'], hasLength(1));
    expect(await rest.get('/api/sessions/search', query: {'q': ' '}), {
      'results': <Object?>[],
    });
    final sidebar = await rest.get(
      '/api/profiles/sessions/sidebar',
      query: {'recents_exclude': 'cron', 'messaging_exclude': 'cron'},
    );
    expect((sidebar['recents']! as JsonMap)['sessions'], hasLength(1));
    expect((sidebar['cron']! as JsonMap)['sessions'], isEmpty);
    expect((sidebar['messaging']! as JsonMap)['sessions'], isEmpty);
    final all = await rest.get('/api/profiles/sessions');
    expect(all['profile_totals'], {'default': 1});
  });

  group('changes', () {
    Map<String, Object?> identity([JsonMap? more]) => {
      'request_id': 'r1',
      'expected_revision': session.revision,
      'expected_generation': session.generation,
      ...?more,
    };

    test('rename once, however often the request is repeated', () async {
      final body = identity({'title': 'Tea'});
      final path = '/api/sessions/${session.id}';
      final first = await rest.ok('PATCH', path, body: body);
      final again = await rest.ok('PATCH', path, body: body);
      expect(first['ok'], isTrue);
      expect(again['revision'], first['revision']);
      expect((await row())['title'], 'Tea');
    });

    test('are refused without an identity or when stale', () async {
      final path = '/api/sessions/${session.id}';
      final none = await rest.send('PATCH', path, body: {'title': 'x'});
      expect(none.status, 409);
      expect(Rest.text(none), contains('client_upgrade_required'));
      final half = await rest.send(
        'PATCH',
        path,
        body: {'request_id': 'r', 'title': 'x'},
      );
      expect(half.json, {'detail': 'mutation_identity_required'});
      final stale = await rest.send(
        'PATCH',
        path,
        body: identity({'expected_revision': 0, 'title': 'x'}),
      );
      expect(stale.status, 409);
      expect(stale.json, {'detail': 'revision_conflict'});
      expect((await row())['title'], isNot('x'));
    });

    test('delete, and deleting what is gone is fine', () async {
      final path = '/api/sessions/${session.id}';
      final query = {
        'request_id': 'd1',
        'expected_revision': '${session.revision}',
        'expected_generation': '${session.generation}',
      };
      final deleted = await rest.ok('DELETE', path, query: query);
      expect(deleted['deleted_ids'], [session.id]);
      expect((await rest.send('GET', path)).status, 404);
      expect(await rest.ok('DELETE', '/api/sessions/nothing', query: query), {
        'ok': true,
        'already_absent': true,
      });
      final snapshot = await rest.get('$path/mutation-snapshot');
      expect(snapshot['exists'], isFalse);
    });
  });

  test('owner backfill has nothing to do', () async {
    expect(await rest.ok('POST', '/api/sessions/owner-backfill', body: {}), {
      'ok': true,
      'stamped': 0,
      'profile': 'default',
    });
  });

  test('a session of another profile is not found', () async {
    await rest.phone.runtime.agents.create(
      const AgentDraft(name: 'Work', id: 'work'),
    );
    for (final path in [
      '/api/sessions/${session.id}',
      '/api/sessions/${session.id}/messages',
      '/api/sessions/${session.id}/timeline',
    ]) {
      final reply = await rest.send('GET', path, query: {'profile': 'work'});
      expect(reply.status, 404, reason: path);
    }
  });

  test('bad parameters are answered', () async {
    for (final (path, query, status) in [
      ('/api/sessions', {'limit': '101'}, 422),
      ('/api/sessions', {'limit': 'x'}, 422),
      ('/api/sessions', {'offset': '-1'}, 422),
      ('/api/sessions', {'order': 'up'}, 400),
      ('/api/sessions', {'archived': 'yes'}, 400),
      ('/api/sessions/search', {'q': 'a', 'limit': '0'}, 422),
      ('/api/sessions/${session.id}/messages', {'order': 'up'}, 400),
      ('/api/sessions/${session.id}/messages', {'before_cursor': 'x'}, 400),
      ('/api/sessions/${session.id}/messages/x', <String, String>{}, 404),
      ('/api/sessions/nope/messages', <String, String>{}, 404),
    ]) {
      final reply = await rest.send('GET', path, query: query);
      expect(reply.status, status, reason: '$path $query');
    }
  });
}
