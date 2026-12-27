import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:test/test.dart';

import '../support/raw_http.dart';
import 'api_harness.dart';

void main() {
  late Api api;
  setUp(() async => api = await Api.start());

  Future<String> start(
    String input, {
    String? key,
    JsonMap extra = const {},
    Map<String, String> headers = const {},
  }) async {
    final reply = await api.post(
      '/v1/runs',
      {'input': input, ...extra},
      key: key,
      headers: headers,
    );
    expect(reply.status, 202, reason: reply.text);
    return reply.json.str('run_id')!;
  }

  Future<EventReader> events(String run, {String? key, String query = ''}) =>
      api.stream('GET', '/v1/runs/$run/events$query', key: key);

  Future<JsonMap> status(String run, {String? key}) async {
    final reply = await api.get('/v1/runs/$run', key: key);
    expect(reply.status, 200, reason: reply.text);
    return reply.json;
  }

  test('a run is admitted, streamed in events and reported', () async {
    api.phone.model
      ..calls('write_file', {'path': 'a.txt', 'content': 'x'}, 'Writing. ')
      ..says('Done.\n');
    final created = await api.post('/v1/runs', {'input': 'write it'});
    expect(created.json.str('status'), 'started');
    expect(created.json.flag('replayed'), isFalse);
    final run = created.json.str('run_id')!;
    final stream = await events(run);
    expect(stream.headers['content-type'], 'text/event-stream');
    await stream.done;
    expect(stream.raw.toString(), startsWith(': open\n\n'));
    expect(stream.raw.toString(), endsWith(': stream closed\n\n'));
    final frames = stream.frames;
    expect(frames.map((f) => f.event).toSet(), {null});
    expect(frames.map((f) => f.id), [
      for (var i = 0; i < frames.length; i++) '$i',
    ]);
    final list = stream.events;
    expect(list.map((e) => e.str('event')), [
      'message.delta',
      'message.interim',
      'tool.started',
      'tool.completed',
      'message.delta',
      'run.completed',
    ]);
    // The keys of the recorded streams of Hermes.
    expect(list[0].keys, ['event', 'run_id', 'timestamp', 'delta', 'seq']);
    expect(list[1].str('text'), 'Writing.');
    expect(list[2].keys, [
      'event',
      'run_id',
      'timestamp',
      'tool',
      'preview',
      'tool_call_id',
      'seq',
    ]);
    expect(list[3].keys, [
      'event',
      'run_id',
      'timestamp',
      'tool',
      'duration',
      'error',
      'tool_call_id',
      'preview',
      'seq',
    ]);
    expect(list.last.str('output'), 'Done.');
    expect(list.last.object('usage'), {
      'input_tokens': 20,
      'output_tokens': 10,
      'total_tokens': 30,
    });

    final report = await status(run);
    expect(report.str('object'), 'hermes.run');
    expect(report.str('status'), 'completed');
    expect(report.str('output'), 'Done.');
    expect(report.str('last_event'), 'run.completed');
    expect(report.list('pending_controls'), isEmpty);
    expect(report.str('session_id'), isNotNull);
  });

  test('a reader that comes back goes on where it was', () async {
    api.phone.model.says('all of it');
    final run = await start('go');
    final first = await events(run);
    await first.done;
    final again = await events(run, query: '?last_seq=0');
    await again.done;
    expect(again.events.map((e) => e.str('event')), ['run.completed']);
    final header = await api.stream(
      'GET',
      '/v1/runs/$run/events',
      headers: {'last-event-id': '0'},
    );
    await header.done;
    expect(header.events.single.integer('seq'), 1);
  });

  test('a turn goes on when its reader goes away', () async {
    final gate = api.phone.model.waits(first: 'half ', then: 'and half');
    final run = await start('go');
    final stream = await events(run);
    await gate.reached;
    await stream.cancel();
    expect((await status(run)).str('status'), 'running');
    gate.open();
    final rest = await events(run);
    await rest.done;
    expect(rest.events.last.str('output'), 'half and half');
  });

  test('two runs go at once, a third is refused', () async {
    final one = api.phone.model.waits(then: 'first');
    final two = api.phone.model.waits(then: 'second');
    final a = await start('a');
    final b = await start('b');
    final third = await api.post('/v1/runs', {'input': 'c'});
    expect(third.status, 429);
    expect(third.headers['retry-after'], '1');
    expect(third.code, 'rate_limit_exceeded');
    expect(third.error.str('message'), 'Too many concurrent runs (max 2)');
    // The chat endpoints count against the same limit.
    final chat = await api.post('/v1/chat/completions', {
      'messages': [
        {'role': 'user', 'content': 'd'},
      ],
    });
    expect(chat.status, 429);
    await one.reached;
    await two.reached;
    one.open();
    two.open();
    for (final run in [a, b]) {
      await (await events(run)).done;
      expect((await status(run)).str('status'), 'completed');
    }
    expect((await api.post('/v1/runs', {'input': 'c'})).status, 202);
  });

  test('a repeated key runs a turn once, also after a restart', () async {
    api.phone.model.says('once');
    const headers = {'idempotency-key': 'peer-abc123'};
    final run = await start('go', headers: headers);
    await (await events(run)).done;
    final replay = await api.post('/v1/runs', {
      'input': 'go',
    }, headers: headers);
    expect(replay.status, 202);
    expect(replay.json.str('run_id'), run);
    expect(replay.json.flag('replayed'), isTrue);
    expect(replay.headers['idempotency-replayed'], 'true');
    final other = await api.post('/v1/runs', {
      'input': 'something else',
    }, headers: headers);
    expect((other.status, other.code), (409, 'idempotency_key_conflict'));
    expect(api.phone.model.requests, hasLength(1));
    final bad = await api.post(
      '/v1/runs',
      {'input': 'go'},
      headers: {'idempotency-key': 'x' * 256},
    );
    expect(bad.code, 'invalid_idempotency_key');
  });

  test('a run and its key are still known after a restart', () async {
    api.phone.model.says('kept');
    const headers = {'idempotency-key': 'k-restart'};
    final run = await start('go', headers: headers);
    await (await events(run)).done;
    await api.restart();
    final report = await status(run);
    expect(report.str('status'), 'completed');
    expect(report.str('output'), 'kept');
    final replay = await api.post('/v1/runs', {
      'input': 'go',
    }, headers: headers);
    expect(replay.json.str('run_id'), run);
    expect(replay.json.flag('replayed'), isTrue);
    expect(api.phone.model.requests, hasLength(1));
    // The events of before are not kept on disk.
    expect((await api.get('/v1/runs/$run/events')).status, 404);
  });

  test('stop interrupts a running turn', () async {
    api.phone.model.hangs(first: 'word ');
    final run = await start('go');
    final stream = await events(run);
    await stream.until((s) => s.frames.isNotEmpty);
    final stop = await api.post(
      '/v1/runs/$run/stop',
      const <String, Object?>{},
    );
    expect(stop.json.str('run_id'), run);
    expect(stop.json.str('status'), 'stopping');
    expect(stop.json.str('admission_id'), isNotNull);
    await stream.done;
    final end = stream.events.last;
    expect(end.str('event'), 'run.cancelled');
    expect(end.flag('interrupted'), isTrue);
    expect(end.flag('completed'), isFalse);
    final report = await status(run);
    expect(report.str('status'), 'cancelled');
    expect(report.str('output'), 'word');
    final again = await api.post('/v1/runs/$run/stop', '{}');
    expect((again.status, again.code), (409, 'run_not_active'));
    // Nothing is left waiting behind the stopped turn.
    api.phone.model.says('next');
    final next = await start(
      'and then',
      extra: {'session_id': report.str('session_id')},
    );
    await (await events(next)).done;
    expect((await status(next)).str('status'), 'completed');
  });

  test('a waiting run is cancelled without running', () async {
    final gate = api.phone.model.waits(then: 'first');
    final first = await start('a');
    final session = (await status(first)).str('session_id')!;
    final second = await start('b', extra: {'session_id': session});
    expect((await status(second)).str('status'), 'queued');
    final refused = await api.post('/v1/runs/$first/cancel', '{}');
    expect(refused.code, 'run_not_cancellable');
    final cancelled = await api.post('/v1/runs/$second/cancel', '{}');
    expect(cancelled.json.str('status'), 'cancelled');
    gate.open();
    await (await events(first)).done;
    expect(api.phone.model.requests, hasLength(1));
  });

  test('steer adds a note to the running turn only', () async {
    final gate = api.phone.model.waits(first: 'a ', then: 'b');
    final run = await start('go');
    await gate.reached;
    final empty = await api.post('/v1/runs/$run/steer', {'text': ' '});
    expect((empty.status, empty.code), (400, 'invalid_steer_input'));
    final reply = await api.post('/v1/runs/$run/steer', {'input': 'faster'});
    expect(reply.json, {
      'object': 'hermes.run.steer',
      'run_id': run,
      'accepted': true,
    });
    gate.open();
    final stream = await events(run);
    await stream.done;
    expect(stream.events.map((e) => e.str('event')), contains('run.steered'));
    final late = await api.post('/v1/runs/$run/steer', {'input': 'x'});
    expect((late.status, late.code), (409, 'run_not_accepting_steer'));
  });

  test('a failed turn says so without the words of the provider', () async {
    api.phone.model.fails(LlmFailure.formatError);
    final run = await start('go');
    final stream = await events(run);
    await stream.done;
    expect(stream.events.last.str('event'), 'run.failed');
    final report = await status(run);
    expect(report.str('status'), 'failed');
    expect(report.str('error'), contains('could not answer'));
  });

  test('a run of another caller does not exist', () async {
    api.phone.model.says('private');
    final run = await start('go');
    for (final (method, suffix) in [
      ('GET', ''),
      ('GET', '/events'),
      ('POST', '/stop'),
      ('POST', '/steer'),
      ('POST', '/approval'),
    ]) {
      final reply = await api.send(
        method,
        '/v1/runs/$run$suffix',
        body: method == 'POST' ? '{}' : null,
        key: api.peerKey,
      );
      expect((reply.status, reply.code), (404, 'run_not_found'));
    }
    expect((await api.get('/v1/runs/run_nothing')).status, 404);
  });

  test('refuses requests that are wrong', () async {
    Future<(int, String?)> post(Object body) async {
      final reply = await api.post('/v1/runs', body);
      return (reply.status, reply.error.str('message'));
    }

    expect(await post('{'), (400, 'Invalid JSON'));
    expect(await post('[1]'), (400, 'Request body must be a JSON object'));
    expect(await post(<String, Object?>{}), (400, "Missing 'input' field"));
    expect(
      await post({
        'input': [
          {'role': 'user', 'content': ''},
        ],
      }),
      (400, 'No user message found in input'),
    );
    final busy = await api.post('/v1/runs', {
      'input': 'x',
      'if_busy': 'interrupt',
    });
    expect(busy.code, 'invalid_if_busy');
    // Announced as too large, it is refused before it is sent.
    final big = await rawHttp(
      api.port,
      method: 'POST',
      path: '/v1/runs',
      headers: {
        'Authorization': 'Bearer ${api.ownerKey}',
        'Content-Length': '10000001',
      },
      rest: '{"input":',
      keepsOpen: true,
    );
    expect(big.status, 413);
    expect(big.json, {
      'error': {'message': 'Request body too large.', 'code': 'body_too_large'},
    });
    expect(api.phone.model.requests, isEmpty);
  });
}
