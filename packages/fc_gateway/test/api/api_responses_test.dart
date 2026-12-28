import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'api_harness.dart';

void main() {
  late Api api;
  setUp(() async => api = await Api.start());

  Future<Reply> respond(
    JsonMap body, {
    Map<String, String> headers = const {},
  }) => api.post('/v1/responses', body, headers: headers);

  String textOf(JsonMap response) =>
      response.objects('output').last.objects('content').single.str('text')!;

  test('the model is the one that answered', () async {
    api.phone.model
      ..says('one')
      ..says('two');
    final body = {'input': 'hello', 'model': 'another-model'};
    expect((await respond(body)).json.str('model'), 'fake-model');
    final stream = await api.stream(
      'POST',
      '/v1/responses',
      body: {...body, 'stream': true},
    );
    await stream.done;
    expect(
      stream.events.first.object('response')!.str('model'),
      isNot('another-model'),
    );
    expect(stream.events.last.object('response')!.str('model'), 'fake-model');
  });

  test('a response is stored, read, continued and deleted', () async {
    api.phone.model
      ..says('first')
      ..says('second');
    final reply = await respond({'input': 'hello', 'store': true});
    expect(reply.status, 200, reason: reply.text);
    final first = reply.json;
    expect(first.keys, [
      'id',
      'object',
      'status',
      'created_at',
      'model',
      'output',
      'usage',
    ]);
    expect(first.str('id'), matches(r'^resp_[0-9a-f]{28}$'));
    expect(first.str('status'), 'completed');
    expect(first.objects('output').single, {
      'type': 'message',
      'role': 'assistant',
      'content': [
        {'type': 'output_text', 'text': 'first'},
      ],
    });
    final session = reply.headers['x-hermes-session-id'];

    final read = await api.get('/v1/responses/${first.str('id')}');
    expect(read.json, first);
    final next = await respond({
      'input': 'again',
      'previous_response_id': first.str('id'),
    });
    expect(next.headers['x-hermes-session-id'], session);
    expect(textOf(next.json), 'second');

    final gone = await api.send('DELETE', '/v1/responses/${first.str('id')}');
    expect(gone.json, {
      'id': first.str('id'),
      'object': 'response',
      'deleted': true,
    });
    expect((await api.get('/v1/responses/${first.str('id')}')).status, 404);
    expect(
      (await api.send('DELETE', '/v1/responses/${first.str('id')}')).status,
      404,
    );
  });

  test('nothing of a chat that was deleted is kept', () async {
    api.phone.model
      ..says('first')
      ..says('second');
    final runtime = api.phone.runtime;
    Future<void> delete(Reply reply) => runtime.sessions.mutate(
      SessionMutation(
        requestId: 'delete',
        sessionId: reply.headers['x-hermes-session-id']!,
        change: const DeleteSession(),
      ),
      by: Principal.owner,
    );

    final first = await respond({'input': 'my secret', 'conversation': 'a'});
    await delete(first);
    expect(runtime.storage.readAll('api.resp.'), isEmpty);
    expect(runtime.storage.readAll('api.conv.'), isEmpty);
    final id = first.json.str('id');
    expect((await api.get('/v1/responses/$id')).status, 404);

    // Nobody tells the server while it does not run.
    final second = await respond({'input': 'my secret', 'conversation': 'a'});
    expect(second.status, 200, reason: second.text);
    await api.restart(meanwhile: () => delete(second));
    api.phone.model.says('third');
    final third = await respond({'input': 'hello', 'conversation': 'a'});
    expect(third.status, 200, reason: third.text);
    final old = second.json.str('id');
    expect((await api.get('/v1/responses/$old')).status, 404);
    expect(
      runtime.storage.readAll('api.resp.').values.join(),
      isNot(contains('my secret')),
    );
  });

  test('going back to an older response branches', () async {
    api.phone.model
      ..says('one')
      ..says('two')
      ..says('other');
    final one = await respond({'input': 'a', 'conversation': 'plans'});
    await respond({'input': 'b', 'conversation': 'plans'});
    final back = await respond({
      'input': 'c',
      'previous_response_id': one.json.str('id'),
    });
    expect(
      back.headers['x-hermes-session-id'],
      isNot(one.headers['x-hermes-session-id']),
    );
    final messages = await api.get(
      '/api/sessions/${back.headers['x-hermes-session-id']}/messages',
    );
    expect(messages.json.objects('data').map((m) => m.str('content')), [
      'a',
      'one',
      'c',
      'other',
    ]);
  });

  test('tools show as calls and their results', () async {
    api.phone.model
      ..calls('write_file', {'path': 'a.txt', 'content': 'x'}, 'Ok. ')
      ..says('Done.');
    final reply = await respond({'input': 'write'});
    final output = reply.json.objects('output');
    expect(output.map((o) => o.str('type')), [
      'function_call',
      'function_call_output',
      'message',
    ]);
    expect(output[0].str('call_id'), output[1].str('call_id'));
    expect(textOf(reply.json), 'Done.');
  });

  test('a stream has the events of the recorded one', () async {
    api.phone.model
      ..calls('write_file', {'path': 'a.txt', 'content': 'x'}, 'Ok. ')
      ..says('Done.');
    final stream = await api.stream(
      'POST',
      '/v1/responses',
      body: {'input': 'write', 'stream': true},
    );
    await stream.done;
    expect(stream.frames.map((f) => f.event), [
      'response.created',
      'response.output_item.added',
      'response.output_text.delta',
      'response.output_item.added',
      'response.output_item.done',
      'response.output_item.added',
      'response.output_item.done',
      'response.output_text.delta',
      'response.output_text.done',
      'response.output_item.done',
      'response.completed',
    ]);
    final events = stream.events;
    expect(events.map((e) => e.integer('sequence_number')), [
      for (var i = 0; i < events.length; i++) i,
    ]);
    for (var i = 0; i < events.length; i++) {
      expect(events[i].str('type'), stream.frames[i].event);
    }
    expect(events[2].keys, [
      'type',
      'item_id',
      'output_index',
      'content_index',
      'delta',
      'logprobs',
      'sequence_number',
    ]);
    expect(events[8].str('text'), 'Ok. \n\nDone.');
    final done = events.last.object('response')!;
    final read = await api.get('/v1/responses/${done.str('id')}');
    expect(read.json, done);
  });

  test('a repeated key gives the same response', () async {
    api.phone.model.says('once');
    const headers = {'idempotency-key': 'r-1'};
    final first = await respond({'input': 'go'}, headers: headers);
    final second = await respond({'input': 'go'}, headers: headers);
    expect(second.json, first.json);
    expect(api.phone.model.requests, hasLength(1));
  });

  test('a response of another caller does not exist', () async {
    final reply = await respond({'input': 'go'});
    final id = reply.json.str('id');
    expect((await api.get('/v1/responses/$id', key: api.peerKey)).status, 404);
  });

  test('refuses requests that are wrong', () async {
    Future<(int, String?)> post(Object body) async {
      final reply = await api.post('/v1/responses', body);
      return (reply.status, reply.error.str('message'));
    }

    expect(await post('{'), (400, 'Invalid JSON in request body'));
    expect(await post(<String, Object?>{}), (400, "Missing 'input' field"));
    expect(await post({'input': ''}), (400, 'No user message found in input'));
    expect(
      await post({
        'input': 'x',
        'conversation': 'a',
        'previous_response_id': 'b',
      }),
      (400, "Cannot use both 'conversation' and 'previous_response_id'"),
    );
    expect(await post({'input': 'x', 'previous_response_id': 'resp_no'}), (
      404,
      'Previous response not found: resp_no',
    ));
    expect((await api.post('/v1/responses', {}, key: '')).status, 401);
    expect(api.phone.model.requests, isEmpty);
  });
}
