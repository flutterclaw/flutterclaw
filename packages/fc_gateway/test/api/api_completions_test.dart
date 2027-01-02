import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'api_harness.dart';

void main() {
  late Api api;
  setUp(() async => api = await Api.start());

  JsonMap asks(String text, [List<JsonMap> before = const []]) => {
    'model': 'hermes-agent',
    'messages': [
      ...before,
      {'role': 'user', 'content': text},
    ],
  };

  Future<Reply> complete(
    JsonMap body, {
    Map<String, String> headers = const {},
    String? key,
  }) => api.post('/v1/chat/completions', body, headers: headers, key: key);

  test('the model is the one that answered', () async {
    Future<List<String?>> named(String? model) async {
      api.phone.model
        ..says('one')
        ..says('two');
      final body = {'messages': asks('hello')['messages'], 'model': ?model};
      final whole = (await complete(body)).json.str('model');
      final stream = await api.stream(
        'POST',
        '/v1/chat/completions',
        body: {...body, 'stream': true},
      );
      await stream.done;
      final events = stream.events;
      return [whole, events.first.str('model'), events.last.str('model')];
    }

    final agent = (await api.get('/v1/models')).json
        .objects('data')
        .first
        .str('id');
    expect(await named(null), [agent, agent, agent]);
    expect(await named(agent), [agent, agent, agent]);
    expect(await named('another-model'), ['fake-model', agent, 'fake-model']);
  });

  test('a completion has the shape of OpenAI', () async {
    api.phone.model.says('Mock reply.', reasoning: 'Thinking.');
    final reply = await complete(asks('hello api'));
    expect(reply.status, 200, reason: reply.text);
    expect(reply.headers['x-hermes-session-id'], startsWith('api-'));
    final json = reply.json;
    expect(json.str('id'), matches(r'^chatcmpl-[0-9a-f]{29}$'));
    expect(json.str('object'), 'chat.completion');
    expect(json.objects('choices').single, {
      'index': 0,
      'message': {
        'role': 'assistant',
        'content': 'Mock reply.',
        'reasoning_content': 'Thinking.',
      },
      'finish_reason': 'stop',
    });
    expect(json.object('usage'), {
      'prompt_tokens': 10,
      'completion_tokens': 5,
      'total_tokens': 15,
    });
  });

  test('the history a client sends decides which session goes on', () async {
    api.phone.model
      ..says('one')
      ..says('two')
      ..says('other');
    final first = await complete(asks('a'));
    final name = first.headers['x-hermes-session-id']!;
    const history = [
      {'role': 'user', 'content': 'a'},
      {'role': 'assistant', 'content': 'one'},
    ];
    final second = await complete(asks('b', history));
    expect(second.headers['x-hermes-session-id'], name);
    expect(api.phone.model.requests, hasLength(2));
    final sessions = api.phone.runtime.sessions;
    expect(sessions.list(const SessionQuery()).total, 1);
    // The same start again is a new conversation, not a third turn.
    final restarted = await complete(asks('a'));
    expect(restarted.headers['x-hermes-session-id'], name);
    expect(sessions.list(const SessionQuery()).total, 2);
  });

  test('two people who begin the same way have two sessions', () async {
    final names = {
      for (final key in ['ana', 'ben', null])
        (await complete(
          asks('hello'),
          headers: {'x-hermes-session-key': ?key},
        )).headers['x-hermes-session-id'],
    };
    expect(names, hasLength(3));
    final again = await complete(
      asks('and?', const [
        {'role': 'user', 'content': 'hello'},
        {'role': 'assistant', 'content': 'ok'},
      ]),
      headers: {'x-hermes-session-key': 'ana'},
    );
    expect(again.headers['x-hermes-session-id'], names.first);
    final sessions = api.phone.runtime.sessions;
    expect(sessions.list(const SessionQuery()).total, 3);
  });

  test('a new session starts with what was said elsewhere', () async {
    api.phone.model.says('yes');
    final reply = await complete(
      asks('and now?', const [
        {'role': 'system', 'content': 'You are terse.'},
        {'role': 'user', 'content': 'earlier'},
        {'role': 'assistant', 'content': 'noted'},
      ]),
      headers: {'x-hermes-session-id': 'thread-1'},
    );
    expect(reply.headers['x-hermes-session-id'], 'thread-1');
    final messages = await api.get('/api/sessions/thread-1/messages');
    expect(messages.json.objects('data').map((m) => m.str('content')), [
      'earlier',
      'noted',
      'and now?',
      'yes',
    ]);
  });

  test('a stream has the chunks of the recorded one', () async {
    api.phone.model
      ..calls('write_file', {'path': 'a.txt', 'content': 'x'}, 'Let me. ')
      ..says('Done.');
    final stream = await api.stream(
      'POST',
      '/v1/chat/completions',
      body: {...asks('go'), 'stream': true},
    );
    expect(stream.headers['x-hermes-session-id'], isNotNull);
    await stream.done;
    final frames = stream.frames;
    expect(frames.last.data, '[DONE]');
    final events = stream.events;
    expect(events.first.objects('choices').single, {
      'index': 0,
      'delta': {'role': 'assistant'},
      'finish_reason': null,
    });
    expect(events.first.keys, ['id', 'object', 'created', 'model', 'choices']);
    final text = [
      for (final event in events)
        if (event.str('object') == 'chat.completion.chunk')
          event.objects('choices').single.object('delta')?.str('content') ?? '',
    ].join();
    expect(text, 'Let me. \n\nDone.');
    final tools = [
      for (final frame in frames)
        if (frame.event == 'hermes.tool.progress')
          asJsonMap(jsonDecode(frame.data))!,
    ];
    expect(tools.map((t) => t.str('status')), ['running', 'completed']);
    expect(tools.first.keys, [
      'tool',
      'emoji',
      'label',
      'toolCallId',
      'status',
    ]);
    expect(tools.last.keys, ['tool', 'toolCallId', 'status']);
    final last = events.last;
    expect(last.objects('choices').single.str('finish_reason'), 'stop');
    expect(last.object('usage')!.integer('total_tokens'), 30);
  });

  test('leaving a stream stops the turn', () async {
    api.phone.model.hangs(first: 'partial ');
    final stream = await api.stream(
      'POST',
      '/v1/chat/completions',
      body: {...asks('go'), 'stream': true},
    );
    await stream.until((s) => s.raw.toString().contains('partial'));
    await stream.cancel();
    await api.phone.until(() => api.phone.runtime.sessions.active.isEmpty);
  });

  test('an approval of a stream is answered through the runs', () async {
    final tool = FakeTool('send_it', risk: ToolRisk.outbound);
    api.phone.runtime.tools.register(tool);
    api.phone.model
      ..calls('send_it')
      ..says('Sent.');
    final stream = await api.stream(
      'POST',
      '/v1/chat/completions',
      body: {...asks('send'), 'stream': true},
    );
    await stream.until((s) => s.raw.toString().contains('approval.request'));
    final frame = stream.frames.firstWhere(
      (f) => f.event == 'approval.request',
    );
    final request = asJsonMap(jsonDecode(frame.data))!;
    expect(request.str('run_id'), startsWith('chatcmpl-'));
    final answer = await api.post(
      '/v1/runs/${request.str('run_id')}/approval',
      {
        'request_id': request.str('request_id'),
        'execution_generation': request.integer('execution_generation'),
        'choice': 'once',
      },
    );
    expect(answer.json.str('status'), 'resolved');
    await stream.done;
    expect(tool.calls, hasLength(1));
  });

  test('a turn that failed without a word is an error', () async {
    api.phone.model.fails(LlmFailure.formatError);
    final reply = await complete(asks('go'));
    expect(reply.status, 502);
    expect(reply.code, 'agent_incomplete');
    expect(reply.error.str('type'), 'server_error');
    expect(reply.headers['x-hermes-completed'], 'false');
    api.phone.model.fails(LlmFailure.formatError, first: 'some ');
    final partial = await complete(asks('again'));
    expect(partial.status, 200, reason: partial.text);
    expect(partial.headers['x-hermes-partial'], 'true');
    expect(
      partial.json.objects('choices').single.str('finish_reason'),
      'error',
    );
    expect(partial.json.object('hermes')!.flag('completed'), isFalse);
  });

  test('a repeated key answers from the same turn', () async {
    api.phone.model.says('once');
    const headers = {'idempotency-key': 'k-1'};
    final first = await complete(asks('go'), headers: headers);
    final second = await complete(asks('go'), headers: headers);
    expect(
      second.json.objects('choices').single.object('message')!.str('content'),
      'once',
    );
    expect(
      second.headers['x-hermes-session-id'],
      first.headers['x-hermes-session-id'],
    );
    expect(api.phone.model.requests, hasLength(1));
  });

  test('refuses requests that are wrong', () async {
    Future<(int, String?)> post(Object body) async {
      final reply = await api.post('/v1/chat/completions', body);
      return (reply.status, reply.error.str('message'));
    }

    expect(await post('{'), (400, 'Invalid JSON in request body'));
    expect(await post(<String, Object?>{}), (
      400,
      "Missing or invalid 'messages' field",
    ));
    expect(
      await post({
        'messages': [1],
      }),
      (400, "Missing or invalid 'messages' field"),
    );
    expect(
      await post({
        'messages': [
          {'role': 'system', 'content': 'x'},
        ],
      }),
      (400, 'No user message found in messages'),
    );
    final audio = await complete({
      'messages': [
        {
          'role': 'user',
          'content': [
            {'type': 'input_audio'},
          ],
        },
      ],
    });
    expect(audio.code, 'unsupported_content_type');
    expect(audio.error.str('param'), 'messages[0].content');
    final bad = await complete(
      asks('x'),
      headers: {'x-hermes-session-id': 'a/../b'},
    );
    expect(bad.error.str('message'), 'Invalid session ID');
    expect((await complete(asks('x'), key: '')).status, 401);
    expect(api.phone.model.requests, isEmpty);
  });
}
