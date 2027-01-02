import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart'
    show DeleteSession, Principal, SessionMutation;
import 'package:test/test.dart';

import 'api_harness.dart';

void main() {
  late Api api;
  setUp(() async => api = await Api.start());

  Future<JsonMap> create([JsonMap body = const {}, String? key]) async {
    final reply = await api.post('/api/sessions', body, key: key);
    expect(reply.status, 201, reason: reply.text);
    expect(reply.json.str('object'), 'hermes.session');
    return reply.json.object('session')!;
  }

  test('a session is created, read, changed and deleted', () async {
    final made = await create({'title': 'Plans'});
    final id = made.str('id')!;
    expect(made.str('source'), 'api_server');
    expect(made['ended_at'], isNull);
    expect(made['started_at'], isA<double>());
    final read = await api.get('/api/sessions/$id');
    expect(read.json.object('session')!.str('title'), 'Plans');

    final patched = await api.send(
      'PATCH',
      '/api/sessions/$id',
      body: {'title': 'Better plans', 'pinned': true, 'unread': true},
    );
    final session = patched.json.object('session')!;
    expect(session.str('title'), 'Better plans');
    expect(session.flag('pinned'), isTrue);
    expect(session['unread'], isTrue);
    expect(session['last_read_at'], 0);

    // A change of one field leaves the others alone.
    final renamed = await api.send(
      'PATCH',
      '/api/sessions/$id',
      body: {'title': 'Best plans'},
    );
    expect(renamed.json.object('session')!.flag('pinned'), isTrue);

    final list = (await api.get('/api/sessions')).json;
    expect(list.str('object'), 'list');
    expect(list.objects('data').map((s) => s.str('id')), contains(id));
    expect(list.integer('limit'), 50);
    expect(list.flag('has_more'), isFalse);

    final gone = await api.send('DELETE', '/api/sessions/$id');
    expect(gone.json, {
      'object': 'hermes.session.deleted',
      'id': id,
      'deleted': true,
    });
    final after = await api.get('/api/sessions/$id');
    expect((after.status, after.code), (404, 'session_not_found'));
  });

  test('a client may name its session', () async {
    final made = await create({'id': 'my-own-name'});
    final read = await api.get('/api/sessions/my-own-name');
    expect(read.json.object('session')!.str('id'), made.str('id'));
    final again = await api.post('/api/sessions', {'id': 'my-own-name'});
    expect((again.status, again.code), (409, 'session_exists'));
  });

  test('nothing is left of a deleted session', () async {
    final storage = api.phone.runtime.storage;
    List<String> notes() => [
      ...storage.readAll('api.owner.').keys,
      ...storage.readAll('api.alias.').keys,
    ];
    final kept = (await create({'id': 'kept'})).str('id')!;
    final before = notes();
    expect(before, hasLength(2));
    final id = (await create({'id': 'gone'})).str('id')!;
    expect(notes(), hasLength(4));
    // Not over this API: the user deletes it in the app.
    await api.phone.runtime.sessions.mutate(
      SessionMutation(
        sessionId: id,
        requestId: 'delete-1',
        change: const DeleteSession(),
      ),
      by: Principal.owner,
    );
    expect(notes(), before);
    expect((await api.get('/api/sessions/kept')).json, isNotEmpty);
    expect(before.first, endsWith(kept));
  });

  test('refuses what it cannot do', () async {
    final id = (await create()).str('id')!;
    Future<(int, String?)> patch(Object body) async {
      final reply = await api.send('PATCH', '/api/sessions/$id', body: body);
      return (reply.status, reply.code);
    }

    expect(await patch({'model': 'x'}), (400, 'unsupported_session_field'));
    expect(await patch({'end_reason': 'x'}), (
      400,
      'unsupported_session_field',
    ));
    expect(await patch({'pinned': 'yes'}), (400, 'invalid_session_field'));
    expect(await patch({'title': 'x' * 2000}), (400, 'invalid_title'));
    expect(await patch('{'), (400, null));
    expect(await patch('[]'), (400, null));
    final post = await api.post('/api/sessions', {'id': 'a/b'});
    expect(post.code, 'invalid_session_id');
    final prompt = await api.post('/api/sessions', {'system_prompt': 'x'});
    expect(prompt.code, 'invalid_system_prompt');
  });

  test('labels of origin that change behaviour are not taken', () async {
    expect((await create({'source': 'cron'})).str('source'), 'api_server');
    expect(
      (await create({'source': 'gui'}, api.peerKey)).str('source'),
      'api_server',
    );
    expect(
      (await create({'source': 'bot_peer_dm'}, api.peerKey)).str('source'),
      'bot_peer_dm',
    );
  });

  test('a peer sees only the sessions it started', () async {
    final own = (await create({'title': 'Mine'}, api.peerKey)).str('id')!;
    final theirs = (await create({'title': 'Theirs'})).str('id')!;
    final chat = await api.phone.ask('a private matter');

    final list = (await api.get('/api/sessions', key: api.peerKey)).json;
    expect(list.objects('data').map((s) => s.str('id')), [own]);
    for (final hidden in [theirs, chat.sessionId]) {
      for (final (method, path) in [
        ('GET', '/api/sessions/$hidden'),
        ('GET', '/api/sessions/$hidden/messages'),
        ('DELETE', '/api/sessions/$hidden'),
        ('PATCH', '/api/sessions/$hidden'),
        ('POST', '/api/sessions/$hidden/fork'),
        ('POST', '/api/sessions/$hidden/chat'),
      ]) {
        final reply = await api.send(
          method,
          path,
          body: method == 'GET' ? null : {'message': 'x'},
          key: api.peerKey,
        );
        expect(reply.status, 404, reason: '$method $path ${reply.text}');
      }
    }
    // The owner's key sees all of them.
    final all = (await api.get('/api/sessions')).json.objects('data');
    expect(all.map((s) => s.str('id')), containsAll([own, theirs]));
  });

  test('messages come in pages, newest page first', () async {
    final id = (await create()).str('id')!;
    for (var i = 0; i < 3; i++) {
      api.phone.model.says('answer $i');
      await api.post('/api/sessions/$id/chat', {'message': 'question $i'});
    }
    final all = (await api.get('/api/sessions/$id/messages')).json;
    expect(all.str('object'), 'list');
    expect(all.str('session_id'), id);
    expect(all.objects('data').map((m) => m.str('content')), [
      'question 0',
      'answer 0',
      'question 1',
      'answer 1',
      'question 2',
      'answer 2',
    ]);
    final first = all.objects('data').first;
    expect(first.str('role'), 'user');
    expect(first['timestamp'], isA<double>());
    expect(first.keys, containsAll(['tool_calls', 'finish_reason']));

    final last = (await api.get('/api/sessions/$id/messages?limit=2')).json;
    expect(last.objects('data').map((m) => m.str('content')), [
      'question 2',
      'answer 2',
    ]);
    final page = last.object('pagination')!;
    expect(page.flag('has_more'), isTrue);
    final before = (await api.get(
      '/api/sessions/$id/messages?limit=2'
      '&before_cursor=${page.str('next_cursor')}',
    )).json;
    expect(before.objects('data').map((m) => m.str('content')), [
      'question 1',
      'answer 1',
    ]);
    final oldest = (await api.get(
      '/api/sessions/$id/messages?order=oldest&limit=2',
    )).json;
    expect(oldest.objects('data').map((m) => m.str('content')), [
      'question 0',
      'answer 0',
    ]);

    final message = first.integer('id')!;
    final one = (await api.get('/api/sessions/$id/messages/$message')).json;
    expect(one.str('object'), 'hermes.message');
    expect(one.object('data')!.str('content'), 'question 0');
    final missing = await api.get('/api/sessions/$id/messages/999999');
    expect((missing.status, missing.code), (404, 'message_not_found'));

    for (final query in [
      'order=sideways',
      'limit=-1',
      'offset=x',
      'tool_preview_chars=0',
      'order=oldest&before_cursor=3',
    ]) {
      final bad = await api.get('/api/sessions/$id/messages?$query');
      expect((bad.status, bad.code), (400, 'invalid_pagination'));
    }
  });

  test('tool rows are cut on request and hold no paths of the phone', () async {
    final id = (await create()).str('id')!;
    final workspace = api.phone.runtime.agents.defaultAgent.workspace;
    api.phone.model
      ..calls('write_file', {'path': '$workspace/a.txt', 'content': 'hello'})
      ..calls('read_file', {'path': 'a.txt'})
      ..says('Saved at $workspace/a.txt');
    await api.post('/api/sessions/$id/chat', {'message': 'save'});
    final reply = await api.get(
      '/api/sessions/$id/messages?tool_preview_chars=4',
    );
    expect(reply.text, isNot(contains(workspace)));
    expect(reply.text, isNot(contains(api.phone.directory.path)));
    final tool = reply.json
        .objects('data')
        .firstWhere((m) => m.str('role') == 'tool');
    expect(tool.str('content')!.length, 4);
    expect(tool.flag('content_truncated'), isTrue);
    expect(tool.integer('content_chars'), greaterThan(4));
  });

  test('a fork copies the conversation', () async {
    final id = (await create({'title': 'Trip'})).str('id')!;
    api.phone.model.says('ok');
    await api.post('/api/sessions/$id/chat', {'message': 'hello'});
    final fork = await api.post('/api/sessions/$id/fork', {});
    expect(fork.status, 201, reason: fork.text);
    final copy = fork.json.object('session')!;
    expect(copy.str('parent_session_id'), id);
    final messages = await api.get('/api/sessions/${copy.str('id')}/messages');
    expect(messages.json.objects('data'), hasLength(2));
    final named = await api.post('/api/sessions/$id/fork', {'id': 'x'});
    expect(named.status, 400);
  });

  test('a session with a running turn is not deleted', () async {
    final id = (await create()).str('id')!;
    final gate = api.phone.model.waits(first: 'one ');
    final chat = api.post('/api/sessions/$id/chat', {'message': 'go'});
    await gate.reached;
    final reply = await api.send('DELETE', '/api/sessions/$id');
    expect((reply.status, reply.code), (409, 'session_active_turn'));
    gate.open();
    expect((await chat).status, 200);
  });

  test('the calls of hermes peer add and dm, in their order', () async {
    final key = api.peerKey;
    expect((await api.get('/p/hermes/health', key: key)).status, 200);
    const lookup =
        '/p/hermes/api/sessions?limit=200&title=Bot+Chat'
        '&include_hidden=1';
    var found = await api.get(lookup, key: key);
    expect(found.json.objects('data'), isEmpty);
    final made = await api.post('/p/hermes/api/sessions', {
      'title': 'Bot Chat',
      'source': 'bot_peer_dm',
    }, key: key);
    expect(made.status, 201, reason: made.text);
    final id = made.json.object('session')!.str('id')!;
    api.phone.model.says('Hello, friend.');
    final chat = await api.post('/p/hermes/api/sessions/$id/chat', {
      'message': 'hi from the other machine',
      'author': {'name': 'lab', 'kind': 'bot'},
    }, key: key);
    expect(chat.json.object('message')!.str('content'), 'Hello, friend.');
    expect(chat.json.str('session_id'), id);

    // The next time it is found, although it is hidden.
    found = await api.get(lookup, key: key);
    expect(found.json.objects('data').single.str('id'), id);
    final plain = await api.get('/api/sessions', key: key);
    expect(plain.json.objects('data'), isEmpty);
    final twice = await api.post('/api/sessions', {
      'title': 'Bot Chat',
    }, key: key);
    expect((twice.status, twice.code), (400, 'invalid_title'));
    final extra = await api.post('/api/sessions', {
      'title': 'Bot Chat',
      'model': 'x',
    }, key: key);
    expect(extra.code, 'bot_chat_parameters_unsupported');
  });
}
