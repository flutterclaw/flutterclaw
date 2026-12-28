import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../openclaw_lab.dart';

void main() {
  late Lab lab;
  late ScriptedModel model;
  late Wire wire;

  setUp(() async {
    lab = await Lab.open();
    model = lab.phone.model;
    wire = await lab.operator();
  });

  Future<void> say(String key, String text, {required String id}) async {
    model.says('Re: $text');
    await wire.call('chat.send', {
      'sessionKey': key,
      'message': text,
      'idempotencyKey': id,
    });
    await wire.event('chat', (p) => p['runId'] == id && p['state'] == 'final');
  }

  List<JsonMap> rows(JsonMap list) =>
      (list['sessions']! as List).cast<JsonMap>();

  List<Object?> keys(JsonMap list) => [for (final r in rows(list)) r['key']];

  Future<String> why(String method, Map<String, Object?> params) async =>
      (await wire.refusal(method, params))['message']! as String;

  test('conversations of every origin have a key', () async {
    final runtime = lab.phone.runtime;
    model
      ..says('a')
      ..says('b');
    final app = await lab.phone.newSession(title: 'App chat');
    await lab.phone.submit('hello', sessionId: app.id);
    await lab.phone.newSession(
      title: 'Group',
      source: 'telegram',
      key: 'agent:default:telegram:group:42',
    );
    final list = await wire.call('sessions.list');
    expect(
      keys(list),
      unorderedEquals([
        'agent:default:app:${app.id}',
        'agent:default:telegram:group:42',
      ]),
    );
    expect(list, containsPair('totalCount', 2));
    expect(list, containsPair('limitApplied', 100));
    expect(jsonEncode(list), isNot(contains(lab.phone.home)));
    // The key works everywhere.
    await say('agent:default:app:${app.id}', 'from outside', id: 'r1');
    expect(
      runtime.sessions
          .messages(app.id, const MessageQuery())
          .messages
          .map((m) => m.text),
      contains('from outside'),
    );
  });

  test('a chat whose last run failed says so and when', () async {
    await say('one', 'cats', id: 'r1');
    Future<JsonMap> row() async =>
        rows(await wire.call('sessions.list')).single;
    expect(await row(), containsPair('status', 'done'));
    model.fails(LlmFailure.auth);
    await wire.call('chat.send', {
      'sessionKey': 'one',
      'message': 'dogs',
      'idempotencyKey': 'r2',
    });
    await wire.event(
      'chat',
      (p) => p['runId'] == 'r2' && p['state'] == 'error',
    );
    final failed = await row();
    expect(failed, containsPair('status', 'failed'));
    expect(failed['endedAt'], isA<int>());
  });

  test('a chat says that its thinking is shown', () async {
    // The Control UI hides the thinking of a chat that says nothing about it.
    final before = await wire.call('chat.history', {'sessionKey': 'main'});
    expect(before['sessionInfo'], containsPair('reasoningDefault', 'on'));
    model.says('42', reasoning: 'I weigh the options.');
    await say('main', 'How many?', id: 'r1');
    final row = rows(await wire.call('sessions.list')).single;
    expect(row, containsPair('reasoningDefault', 'on'));
    final page = await wire.call('chat.history', {'sessionKey': 'main'});
    expect(jsonEncode(page['messages']), contains('I weigh the options.'));
  });

  test('sessions.list filters and pages', () async {
    await say('one', 'cats', id: 'r1');
    await say('two', 'dogs', id: 'r2');
    await say('three', 'birds', id: 'r3');
    await wire.call('sessions.patch', {'key': 'one', 'pinned': true});
    final page = await wire.call('sessions.list', {'limit': 2});
    expect(page, containsPair('count', 2));
    expect(page, containsPair('nextOffset', 2));
    expect(page, containsPair('hasMore', true));
    final rest = await wire.call('sessions.list', {'limit': 2, 'offset': 2});
    expect(rest, containsPair('nextOffset', null));
    expect({...keys(page), ...keys(rest)}, hasLength(3));
    Future<List<Object?>> found(Map<String, Object?> by) async =>
        keys(await wire.call('sessions.list', by));
    expect(await found({'pinned': true}), ['agent:default:one']);
    expect(await found({'search': 'dogs'}), ['agent:default:two']);
    expect(await found({'activeOnly': true}), isEmpty);
    expect(await found({'archived': true}), isEmpty);
    expect(await found({'projectId': 'p'}), isEmpty);
    expect(await found({'activeMinutes': 5}), hasLength(3));
  });

  test('sessions.create starts one, with a message if there is one', () async {
    final empty = await wire.call('sessions.create', {'label': 'Lab'});
    expect(empty['key'], startsWith('agent:default:dashboard:'));
    expect(empty['runStarted'], isFalse);
    expect((empty['entry']! as JsonMap)['label'], 'Lab');
    expect(empty['resolved'], contains('thinkingLevels'));

    model.says('Hello.');
    final params = {'message': 'hello', 'idempotencyKey': 'c1'};
    final busy = await wire.call('sessions.create', params);
    expect(busy, containsPair('runStarted', true));
    expect(busy, containsPair('runId', 'c1'));
    expect(busy, containsPair('status', 'started'));
    final again = await wire.call('sessions.create', params);
    expect(again['key'], busy['key']);
    expect(again['status'], 'in_flight');

    expect(
      await why('sessions.create', {'worktree': true}),
      'worktree is not supported',
    );
    expect(
      await why('sessions.create', {'fork': true}),
      'fork requires parentSessionKey',
    );
  });

  test('sessions.patch changes a conversation or nothing', () async {
    await say('main', 'hello', id: 'r1');
    final session = lab.phone.runtime.sessions.findByKey('agent:default:main')!;
    final reply = await wire.call('sessions.patch', {
      'key': 'main',
      'label': 'Renamed',
      'pinned': true,
      'unread': false,
      'thinkingLevel': 'high',
      'model': 'fake/other-model',
    });
    expect(reply['key'], 'agent:default:main');
    expect(reply['entry'], containsPair('label', 'Renamed'));
    expect(reply['resolved'], containsPair('model', 'other-model'));
    final changed = lab.phone.runtime.sessions.find(session.id)!;
    expect(changed.title, 'Renamed');
    expect(changed.isPinned, isTrue);
    expect(changed.isUnread, isFalse);
    expect(changed.model, const ModelRef('fake', 'other-model'));

    expect(
      await why('sessions.patch', {'key': 'main', 'model': 'nope/none'}),
      'Unknown provider "nope". Use /models to list providers.',
    );
    expect(
      await why('sessions.patch', {
        'key': 'main',
        'label': 'Not kept',
        'thinkingLevel': 'banana',
      }),
      startsWith('invalid thinkingLevel (use off|'),
    );
    expect(lab.phone.runtime.sessions.find(session.id)!.title, 'Renamed');
    expect(
      await why('sessions.patch', {'key': 'main', 'execAsk': 'off'}),
      startsWith('execSecurity/execAsk are retired'),
    );
    expect(
      await why('sessions.patch', {'key': 'main', 'archived': true}),
      'expectedSessionId required for session lifecycle patch: '
      'agent:default:main',
    );
    expect(
      await why('sessions.patch', {'key': 'main', 'fastMode': true}),
      'fastMode is not supported',
    );
    final archived = await wire.call('sessions.patch', {
      'key': 'main',
      'fastMode': null,
      'model': null,
      'archived': true,
      'expectedSessionId': session.id,
    });
    // The proof `openclaw sessions archive` looks for.
    expect(archived['entry'], containsPair('archivedAt', isA<int>()));
    final last = lab.phone.runtime.sessions.find(session.id)!;
    expect(last.model, isNull);
    expect(last.isArchived, isTrue);
  });

  test('a reset chat keeps its key and starts anew', () async {
    await wire.call('sessions.subscribe');
    // One without a key of its own, begun in the app.
    model.says('a');
    final app = await lab.phone.newSession();
    await lab.phone.submit('hello', sessionId: app.id);
    await wire.event('chat', (p) => p['state'] == 'final');
    final key = 'agent:default:app:${app.id}';
    final reply = await wire.call('sessions.reset', {'key': key});
    expect(reply['key'], key);
    final next = (reply['entry']! as JsonMap)['sessionId'];
    expect(next, isNot(app.id));
    final event = await wire.event(
      'sessions.changed',
      (p) => p['reason'] == 'reset',
    );
    expect(event['sessionKey'], key);
    // Nothing tells of a new chat next to it.
    final told = [
      for (final frame in wire.frames)
        if (frame['event'] == 'sessions.changed')
          (frame['payload']! as JsonMap)['reason'],
    ];
    expect(told.where((reason) => reason == 'create'), hasLength(1));
    final history = await wire.call('chat.history', {'sessionKey': key});
    expect(history['messages'], isEmpty);
    expect(history['sessionId'], next);
    // The one before can still be read by its id.
    final before = await wire.call('chat.history', {
      'sessionKey': key,
      'sessionId': app.id,
    });
    expect(before['messages'], hasLength(2));
    await say(key, 'again', id: 'r2');
    expect(keys(await wire.call('sessions.list')), [key]);
  });

  test('a reset chat keeps the name and the pin somebody gave it', () async {
    await wire.call('sessions.subscribe');
    await say('named', 'hello', id: 'r1');
    await wire.call('sessions.patch', {
      'key': 'named',
      'label': 'Garden',
      'pinned': true,
    });
    final reply = await wire.call('sessions.reset', {'key': 'named'});
    expect(reply['entry'], containsPair('label', 'Garden'));
    final list = await wire.call('sessions.list');
    final row = (list['sessions']! as List<Object?>).single! as JsonMap;
    expect(row['label'], 'Garden');
    expect(row['pinned'], isTrue);
    expect(row['hasMessages'], isFalse);

    // A name that was made from what was written is about that text.
    model.says('About plants');
    await say('other', 'hello', id: 'r2');
    final plain = await wire.call('sessions.reset', {'key': 'other'});
    expect(plain['entry'], isNot(contains('label')));
  });

  test('sessions.delete spares the main chat', () async {
    await wire.call('sessions.subscribe');
    await say('old', 'hello', id: 'r1');
    expect(await wire.call('sessions.delete', {'key': 'old'}), {
      'ok': true,
      'key': 'agent:default:old',
      'deleted': true,
      'archived': <Object?>[],
    });
    final event = await wire.event(
      'sessions.changed',
      (p) => p['reason'] == 'delete',
    );
    expect(event['sessionKey'], 'agent:default:old');
    expect(
      await wire.call('sessions.delete', {'key': 'old'}),
      containsPair('deleted', false),
    );
    expect(
      await why('sessions.delete', {'key': 'main'}),
      'Cannot delete the main session (agent:default:main).',
    );
  });

  test('sessions.compact says when there is nothing to do', () async {
    expect(await wire.call('sessions.compact', {'key': 'main'}), {
      'ok': true,
      'key': 'agent:default:main',
      'compacted': false,
      'reason': 'No chat history to compact.',
    });
    expect(
      await why('sessions.compact', {'key': 'main', 'maxLines': 5}),
      'maxLines is not supported',
    );
  });

  test('going back and branching off return the text to edit', () async {
    await say('main', 'first', id: 'r1');
    await say('main', 'second', id: 'r2');
    final history = await wire.call('chat.history', {'sessionKey': 'main'});
    final second = (history['messages']! as List).cast<JsonMap>()[2];
    final entry = {
      'sessionKey': 'main',
      'entryId': (second['__openclaw']! as JsonMap)['id'],
    };
    final fork = await wire.call('sessions.fork', entry);
    expect(fork['editorText'], 'second');
    final copy = await wire.call('chat.history', {
      'sessionKey': fork['sessionKey'],
    });
    expect(copy['messages'], hasLength(2));
    expect(await wire.call('sessions.rewind', entry), {'editorText': 'second'});
    final left = await wire.call('chat.history', {'sessionKey': 'main'});
    expect(left['messages'], hasLength(2));
    expect(
      await why('sessions.rewind', entry),
      'entryId must be a user message of the active branch',
    );
  });

  test('previews, descriptions, search and lookups', () async {
    await say('main', 'where are the penguins', id: 'r1');
    final session = lab.phone.runtime.sessions.findByKey('agent:default:main')!;
    final preview = await wire.call('sessions.preview', {
      'keys': ['main', 'none', 'agent:ghost:main'],
    });
    final previews = (preview['previews']! as List).cast<JsonMap>();
    expect(previews.map((p) => p['status']), ['ok', 'missing', 'missing']);
    expect(previews.first['items'], [
      {'role': 'user', 'text': 'where are the penguins'},
      {'role': 'assistant', 'text': 'Re: where are the penguins'},
    ]);

    final described = await wire.call('sessions.describe', {'key': 'main'});
    expect(described['session'], containsPair('sessionId', session.id));
    expect(await wire.call('sessions.describe', {'key': 'none'}), {
      'session': null,
    });

    expect(await wire.call('sessions.processes.list', {'key': 'main'}), {
      'sessionId': session.id,
      'processes': <Object?>[],
      'truncated': false,
    });
    expect(
      await why('sessions.processes.list', {'key': 'none'}),
      contains('No session found'),
    );

    final hits = await wire.call('sessions.search', {'query': 'penguins'});
    final hit = (hits['results']! as List).cast<JsonMap>().first;
    expect(hit['sessionKey'], 'agent:default:main');
    expect(hit['messageId'], isA<String>());

    final found = {
      'ok': true,
      'key': 'agent:default:main',
      'agentId': 'default',
    };
    expect(await wire.call('sessions.resolve', {'key': 'main'}), found);
    expect(
      await wire.call('sessions.resolve', {'sessionId': session.id}),
      found,
    );
    expect(
      await why('sessions.resolve', {'key': 'none'}),
      'No session found: none',
    );
    expect(
      await why('sessions.resolve', {'label': 'none'}),
      'No session found with label: none',
    );
  });

  test('the address of a chat in the Control UI finds it', () async {
    const id = '11111111-2222-4333-8444-555555555555';
    const other = '11111111-9999-4333-8444-555555555555';
    Future<void> chat(String id, String label) async {
      final key = 'agent:default:dashboard:$id';
      await say(key, 'hello', id: id);
      await wire.call('sessions.patch', {'key': key, 'label': label});
    }

    await chat(id, 'A garden, in spring');
    // As a browser that never saw the chat asks for `/a-garden-in-spring-1…`.
    final garden = {
      'key': 'agent:default:dashboard:$id',
      'agentId': 'default',
      'displayName': 'A garden, in spring',
    };
    Future<JsonMap> find(JsonMap params) => wire.call('sessions.resolve', {
      'agentId': 'default',
      'allowMissing': true,
      ...params,
    });
    expect(await find({'shortId': '11111111'}), {'ok': true, ...garden});
    expect(await find({'shortId': 'ffffffff'}), {'ok': false});

    await chat(other, 'Taxes');
    final two = await find({'shortId': '11111111'});
    expect(two['ok'], isFalse);
    expect(two['candidates'], unorderedMatches([garden, isA<Object>()]));
    expect(
      await find({'shortId': '11111111', 'slugHint': 'a-garden-in-spring'}),
      {'ok': true, ...garden},
    );
    // One that was put away still opens.
    final open = await wire.call('sessions.describe', {'key': garden['key']});
    await wire.call('sessions.patch', {
      'key': garden['key'],
      'archived': true,
      'expectedSessionId': (open['session']! as JsonMap)['sessionId'],
    });
    expect(await find({'shortId': '111111112222'}), {'ok': true, ...garden});

    expect(
      await find({
        'reference': {'key': 'agent:default:taxes', 'slug': 'taxes'},
      }),
      containsPair('key', 'agent:default:dashboard:$other'),
    );
    expect(
      await find({
        'reference': {'key': garden['key']},
      }),
      {'ok': true, ...garden},
    );
    expect(
      await why('sessions.resolve', {'shortId': 'spring'}),
      'shortId must be 8-32 hexadecimal characters',
    );
  });

  test('sessions.abort works by key and by run', () async {
    final gate = model.waits();
    await wire.call('sessions.send', {
      'key': (await wire.call('sessions.create'))['key'],
      'message': 'wait',
      'idempotencyKey': 'r1',
    });
    await gate.reached;
    expect(await wire.call('sessions.abort', {'runId': 'r1'}), {
      'ok': true,
      'abortedRunId': 'r1',
      'status': 'aborted',
    });
    expect(await wire.call('sessions.abort', {'key': 'main'}), {
      'ok': true,
      'abortedRunId': null,
      'status': 'no-active-run',
    });
    expect(
      await why('sessions.send', {'key': 'none', 'message': 'x'}),
      'No session found: agent:default:none',
    );
  });

  test('sessions.forceKill stops a chat and drops all that waits', () async {
    final gate = model.waits();
    await wire.call('chat.send', {
      'sessionKey': 'main',
      'message': 'wait',
      'idempotencyKey': 'r1',
    });
    await gate.reached;
    final session = lab.phone.runtime.sessions.findByKey('agent:default:main')!;
    // From a chat app, which a usual stop leaves alone.
    await lab.phone.submit('from elsewhere', sessionId: session.id);
    expect(await wire.call('sessions.forceKill', {'key': 'main'}), {
      'ok': true,
      'found': true,
      'sessionKey': 'agent:default:main',
      'subagentsSignalled': 0,
      'subagentsPending': 0,
      'turnsSignalled': 1,
      'turnsFinishing': 0,
      'turnsReleasing': 0,
      'runsStopped': 2,
      'queuedCancelled': 1,
      'resultsPending': 0,
      'failures': <Object?>[],
    });
    await wire.event('chat', (p) => p['state'] == 'aborted');
    expect(
      lab.phone.runtime.sessions.snapshot(session.id, messageLimit: 0).pending,
      isEmpty,
    );
    expect(
      await why('sessions.forceKill', {'key': 'main'}),
      'No session agent:default:main is running on this Gateway.',
    );
  });

  test('a subscription brings the history along', () async {
    await say('main', 'hello', id: 'r1');
    final other = await lab.operator(seed: 2);
    final reply = await other.call('sessions.messages.subscribe', {
      'key': 'main',
      'includeApprovals': true,
      'initialHistory': {'limit': 1},
    });
    expect(reply, containsPair('subscribed', true));
    expect(reply, containsPair('key', 'agent:default:main'));
    expect((reply['approvalReplay']! as JsonMap)['approvals'], isEmpty);
    final history = reply['initialHistory']! as JsonMap;
    expect(history['ok'], isTrue);
    final page = history['payload']! as JsonMap;
    expect(page['messages'], hasLength(1));
    expect(page['totalMessages'], 2);
    final metadata = page['metadata']! as JsonMap;
    expect(metadata['commands'], isNotEmpty);

    await say('main', 'again', id: 'r2');
    final first = await other.event('session.message');
    expect(first['messageSeq'], 3);
    expect(first['sessionKey'], 'agent:default:main');
    expect(await other.call('sessions.messages.unsubscribe', {'key': 'main'}), {
      'subscribed': false,
      'key': 'agent:default:main',
    });
    final before = other.eventsOf('session.message').length;
    await say('main', 'and again', id: 'r3');
    await other.event(
      'chat',
      (p) => p['runId'] == 'r3' && p['state'] == 'final',
    );
    expect(other.eventsOf('session.message'), hasLength(before));
  });

  test('changes made in the app are announced', () async {
    await wire.call('sessions.subscribe');
    final session = await lab.phone.newSession();
    await lab.phone.runtime.sessions.mutate(
      SessionMutation(
        sessionId: session.id,
        requestId: 'x',
        change: const ChangeListing(title: 'Holiday'),
      ),
      by: Principal.owner,
    );
    final event = await wire.event(
      'sessions.changed',
      (p) => p['reason'] == 'patch',
    );
    expect(event['label'], 'Holiday');
    expect(event['session'], containsPair('label', 'Holiday'));
  });

  test('changing needs the right to administer', () async {
    final writer = await lab.operator(
      seed: 2,
      scopes: const ['operator.read', 'operator.write'],
    );
    for (final (method, params) in [
      ('sessions.reset', {'key': 'x'}),
      ('sessions.delete', {'key': 'x'}),
      ('sessions.compact', {'key': 'x'}),
    ]) {
      final error = await writer.refusal(method, params);
      expect(error['message'], 'missing scope: operator.admin');
    }
    final reader = await lab.operator(seed: 3, scopes: const ['operator.read']);
    final error = await reader.refusal('sessions.patch', {'key': 'x'});
    expect(error['message'], 'missing scope: operator.write');
  });
}
