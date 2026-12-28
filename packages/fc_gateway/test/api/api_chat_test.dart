import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'api_harness.dart';

void main() {
  late Api api;
  late String id;
  setUp(() async {
    api = await Api.start();
    final made = await api.post('/api/sessions', <String, Object?>{});
    id = made.json.object('session')!.str('id')!;
  });

  String path([String suffix = '']) => '/api/sessions/$id/chat$suffix';

  test('one turn answers with the message, usage and session', () async {
    api.phone.model.says('Hi there.');
    final reply = await api.send(
      'POST',
      path(),
      body: {'message': 'hello', 'system_message': 'Be brief.'},
      headers: {'x-hermes-session-key': 'scope-1'},
    );
    expect(reply.status, 200, reason: reply.text);
    expect(reply.headers['x-hermes-session-id'], id);
    expect(reply.headers['x-hermes-session-key'], 'scope-1');
    expect(reply.json, {
      'object': 'hermes.session.chat.completion',
      'status': 'completed',
      'session_id': id,
      'message': {'role': 'assistant', 'content': 'Hi there.'},
      'usage': {'input_tokens': 10, 'output_tokens': 5, 'total_tokens': 15},
      'runtime': {
        'provider': 'fake',
        'model': 'fake-model',
        'route_source': 'global',
      },
    });
    expect(api.phone.model.requests, hasLength(1));
    final read = await api.get('/api/sessions/$id');
    expect(read.json.object('session')!.str('model'), 'fake-model');
  });

  test('the stream has the events of Hermes in their order', () async {
    api.phone.model
      ..calls('write_file', {'path': 'a.txt', 'content': 'x'}, 'Let me. ')
      ..says('Done.\n');
    final stream = await api.stream(
      'POST',
      path('/stream'),
      body: {'message': 'go'},
    );
    expect(stream.status, 200);
    expect(stream.headers['content-type'], 'text/event-stream');
    expect(stream.headers['x-hermes-session-id'], id);
    await stream.done;
    final names = stream.frames.map((f) => f.event).toList();
    expect(names, [
      'run.started',
      'message.started',
      'assistant.delta',
      'assistant.commentary',
      'tool.started',
      'tool.completed',
      'assistant.delta',
      'assistant.completed',
      'run.completed',
      'done',
    ]);
    final events = stream.events;
    expect(events.map((e) => e.integer('seq')), [
      for (var i = 1; i <= events.length; i++) i,
    ]);
    for (final event in events) {
      expect(event.keys, containsAll(['session_id', 'run_id', 'seq', 'ts']));
    }
    expect(events[3].str('text'), 'Let me.');
    expect(events[4].keys.take(5), [
      'message_id',
      'tool_name',
      'preview',
      'args',
      'tool_call_id',
    ]);
    expect(events[4].object('args'), {'path': 'a.txt', 'content': 'x'});
    expect(events[7].str('content'), 'Done.');
    expect(events[8].flag('completed'), isTrue);
    final messages = events[8].objects('messages');
    expect(messages.map((m) => m.str('role')), [
      'assistant',
      'tool',
      'assistant',
    ]);
    expect(messages.first.str('content'), 'Let me.');
    expect(messages.last.str('content'), 'Done.');
    // The run of the stream can be asked about like any other.
    final run = await api.get('/v1/runs/${events.first.str('run_id')}');
    expect(run.json.str('status'), 'completed');
  });

  test('a client that leaves the stream stops the turn', () async {
    api.phone.model.hangs(first: 'partial ');
    final stream = await api.stream(
      'POST',
      path('/stream'),
      body: {'message': 'go'},
    );
    await stream.until((s) => s.raw.toString().contains('assistant.delta'));
    final run = stream.events.first.str('run_id')!;
    await stream.cancel();
    await api.phone.until(
      () => !api.phone.runtime.sessions.find(id)!.isRunning,
    );
    final report = await api.get('/v1/runs/$run');
    expect(report.json.str('status'), 'cancelled');
    expect(api.context.connections.all, isEmpty);
  });

  test('an open stream is a connection that signing out ends', () async {
    final key = api.clients.createKey(label: 'tablet');
    api.phone.model.hangs(first: 'x');
    final made = await api.post('/api/sessions', <String, Object?>{});
    final other = made.json.object('session')!.str('id')!;
    final stream = await api.stream(
      'POST',
      '/api/sessions/$other/chat/stream',
      body: {'message': 'go'},
      key: key.token,
    );
    await stream.until((s) => s.frames.isNotEmpty);
    expect(api.context.connections.isConnected(key.client.id), isTrue);
    api.context.connections.signOut(key.client.id);
    await stream.done;
    expect(stream.raw.toString(), isNot(contains('event: done')));
    await api.phone.until(
      () => !api.phone.runtime.sessions.find(other)!.isRunning,
    );
  });

  test('a failed turn ends the stream with an error', () async {
    api.phone.model.fails(LlmFailure.formatError);
    final stream = await api.stream(
      'POST',
      path('/stream'),
      body: {'message': 'go'},
    );
    await stream.done;
    expect(stream.frames.map((f) => f.event), [
      'run.started',
      'message.started',
      'error',
      'done',
    ]);
    api.phone.model.fails(LlmFailure.formatError);
    final reply = await api.post(path(), {'message': 'go'});
    expect(reply.json.str('status'), 'failed');
    expect(
      reply.json.object('message')!.str('content'),
      startsWith('The model could not answer'),
    );
  });

  test('an image comes in as an attachment', () async {
    api.phone.model.says('A pixel.');
    final pixel = base64Encode([137, 80, 78, 71, 13, 10, 26, 10]);
    final reply = await api.post(path(), {
      'message': [
        {'type': 'text', 'text': 'what is this'},
        {
          'type': 'image_url',
          'image_url': {'url': 'data:image/png;base64,$pixel'},
        },
      ],
    });
    expect(reply.status, 200, reason: reply.text);
    final stored = api.phone.runtime.sessions
        .messages(id, const MessageQuery())
        .messages
        .firstWhere((m) => m.role == 'user');
    expect(stored.media.single.mimeType, 'image/png');
    final shown = await api.get('/api/sessions/$id/messages');
    expect(shown.text, isNot(contains(api.phone.directory.path)));
  });

  test('refuses requests that are wrong', () async {
    Future<(int, String?)> chat(Object body, [String suffix = '']) async {
      final reply = await api.post(path(suffix), body);
      return (reply.status, reply.code);
    }

    for (final suffix in ['', '/stream']) {
      expect(await chat(<String, Object?>{}, suffix), (400, 'missing_message'));
      expect(await chat('{', suffix), (400, null));
      expect(await chat({'message': 'x', 'system_message': 1}, suffix), (
        400,
        'invalid_system_message',
      ));
      expect(await chat({'message': 'x', 'author': 'me'}, suffix), (
        400,
        'invalid_author',
      ));
      expect(
        await chat({
          'message': [
            {
              'type': 'image_url',
              'image_url': {'url': 'http://169.254.169.254/x'},
            },
          ],
        }, suffix),
        (400, 'invalid_image_url'),
      );
      expect(
        await chat({
          'message': [
            {'type': 'file', 'file': <String, Object?>{}},
          ],
        }, suffix),
        (400, 'unsupported_content_type'),
      );
      final wrong = await api.post(path(suffix), {
        'message': 'x',
      }, key: 'fcgw_no');
      expect(wrong.status, 401);
      final gone = await api.post('/api/sessions/nope/chat$suffix', {
        'message': 'x',
      });
      expect((gone.status, gone.code), (404, 'session_not_found'));
    }
    expect(api.phone.model.requests, isEmpty);
  });
}
