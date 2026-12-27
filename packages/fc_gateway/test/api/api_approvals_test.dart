import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'gwa_harness.dart';

void main() {
  late Api api;
  setUp(() async => api = await Api.start());

  Future<String> start(String input, {String? key}) async {
    final reply = await api.post('/v1/runs', {'input': input}, key: key);
    expect(reply.status, 202, reason: reply.text);
    return reply.json.str('run_id')!;
  }

  Future<EventReader> events(String run, {String? key}) =>
      api.stream('GET', '/v1/runs/$run/events', key: key);

  Future<JsonMap> status(String run, {String? key}) async {
    final reply = await api.get('/v1/runs/$run', key: key);
    expect(reply.status, 200, reason: reply.text);
    return reply.json;
  }

  /// A tool the owner must allow before it runs.
  FakeTool guarded() {
    final tool = FakeTool('send_it', risk: ToolRisk.outbound);
    api.phone.runtime.tools.register(tool);
    return tool;
  }

  test('an approval is asked, answered and settled', () async {
    final tool = guarded();
    api.phone.model
      ..calls('send_it', {'to': 'x'})
      ..says('Sent.');
    final run = await start('send');
    final stream = await events(run);
    await stream.until((s) => s.raw.toString().contains('approval.request'));
    final asked = stream.events.firstWhere(
      (e) => e.str('event') == 'approval.request',
    );
    expect(asked.str('kind'), 'approval');
    expect(asked.str('prompt_id'), asked.str('request_id'));
    expect(asked.strings('choices'), containsAll(['once', 'deny']));
    final waiting = await status(run);
    expect(waiting.str('status'), 'waiting_for_approval');
    expect(
      waiting.objects('pending_controls').single.keys,
      containsAll(['kind', 'prompt_id', 'command', 'remaining_s']),
    );

    final bare = await api.post('/v1/runs/$run/approval', {'choice': 'once'});
    expect((bare.status, bare.code), (400, 'invalid_params'));
    final answer = {
      'request_id': asked.str('request_id'),
      'execution_generation': asked.integer('execution_generation'),
      'choice': 'approve',
    };
    final stale = await api.post('/v1/runs/$run/approval', {
      ...answer,
      'execution_generation': 99,
    });
    expect((stale.status, stale.code), (409, 'stale_generation'));
    final wrong = await api.post('/v1/runs/$run/approval', {
      ...answer,
      'choice': 'maybe',
    });
    expect(wrong.code, 'invalid_approval_choice');
    final done = await api.post('/v1/runs/$run/approval', answer);
    expect(done.json, {
      'run_id': run,
      'status': 'resolved',
      'prompt_id': asked.str('request_id'),
    });
    await stream.done;
    expect(
      stream.events.map((e) => e.str('event')),
      contains('approval.settled'),
    );
    expect(tool.calls, hasLength(1));
    final late = await api.post('/v1/runs/$run/approval', answer);
    expect(late.json.str('status'), 'already_resolved');
  });

  test('the form of older clients answers without a generation', () async {
    guarded();
    api.phone.model
      ..calls('send_it')
      ..says('No.');
    final run = await start('send');
    final stream = await events(run);
    await stream.until((s) => s.raw.toString().contains('approval.request'));
    final id = stream.events.last.str('request_id');
    final reply = await api.post('/v1/runs/$run/approval', {
      'choice': 'deny',
      'request_id': id,
    });
    expect(reply.json, {
      'object': 'hermes.run.approval_response',
      'run_id': run,
      'choice': 'deny',
      'request_id': id,
      'resolved': 1,
    });
    await stream.done;
  });

  test('a peer never approves and sees no approval', () async {
    guarded();
    api.phone.model
      ..calls('send_it')
      ..says('ok');
    final run = await start('send', key: api.peerKey);
    final stream = await events(run, key: api.peerKey);
    final refused = await api.post('/v1/runs/$run/approval', {
      'request_id': 'x',
      'execution_generation': 1,
      'choice': 'once',
    }, key: api.peerKey);
    expect((refused.status, refused.code), (409, 'permission_denied'));
    final report = await status(run, key: api.peerKey);
    expect(report.list('pending_controls'), isEmpty);
    await api.post('/v1/runs/$run/stop', '{}', key: api.peerKey);
    await stream.done;
    expect(stream.raw.toString(), isNot(contains('approval.request')));
  });
}
