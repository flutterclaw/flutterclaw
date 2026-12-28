import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import '../support/pieces.dart';
import 'api_harness.dart';

/// The model writes a path of the phone a few characters at a time, so that it
/// is split over many pieces.
void main() {
  late Api api;
  late String workspace;

  setUp(() async {
    api = await Api.start();
    workspace = api.phone.runtime.agents.defaultAgent.workspace;
  });

  void says() => api.phone.model.answers(
    inPieces(
      'Saved at $workspace/a.txt, as you asked. See $workspace',
      reasoning: 'It goes to $workspace',
    ),
  );

  const answer = 'Saved at a.txt, as you asked. See .';

  Future<List<JsonMap>> streamed(String path, JsonMap body) async {
    final stream = await api.stream('POST', path, body: body);
    await stream.done;
    expect(stream.raw.toString(), isNot(contains(workspace.substring(0, 12))));
    return stream.events;
  }

  test('a chat of a session', () async {
    final made = await api.post('/api/sessions', {});
    final id = made.json.object('session')!.str('id')!;
    says();
    final events = await streamed('/api/sessions/$id/chat/stream', {
      'message': 'save',
    });
    expect(
      [
        for (final event in events)
          if (event.str('delta') case final delta?
              when event.str('tool_name') == null)
            delta,
      ].join(),
      answer,
    );
    expect(
      [
        for (final event in events)
          if (event.str('tool_name') == '_thinking') event.str('delta'),
      ].join(),
      'It goes to .',
    );
  });

  test('a completion', () async {
    says();
    final events = await streamed('/v1/chat/completions', {
      'messages': [
        {'role': 'user', 'content': 'save'},
      ],
      'stream': true,
    });
    final deltas = [
      for (final event in events)
        for (final choice in event.objects('choices')) ?choice.object('delta'),
    ];
    expect([for (final d in deltas) ?d.str('content')].join(), answer);
    expect(
      [for (final d in deltas) ?d.str('reasoning_content')].join(),
      'It goes to .',
    );
  });

  test('a response', () async {
    says();
    final events = await streamed('/v1/responses', {
      'input': 'save',
      'stream': true,
    });
    expect(
      [
        for (final event in events)
          if (event.str('type') == 'response.output_text.delta')
            event.str('delta'),
      ].join(),
      answer,
    );
  });

  test('a run', () async {
    says();
    final made = await api.post('/v1/runs', {'input': 'save'});
    final stream = await api.stream(
      'GET',
      '/v1/runs/${made.json.str('run_id')}/events',
    );
    await stream.done;
    expect(stream.raw.toString(), isNot(contains(workspace.substring(0, 12))));
    expect(
      [
        for (final event in stream.events)
          if (event.str('event') == 'message.delta') event.str('delta'),
      ].join(),
      answer,
    );
  });
}
