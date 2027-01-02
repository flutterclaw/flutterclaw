import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'api_harness.dart';

void main() {
  late Api api;
  setUp(() async {
    api = await Api.start();
    api.phone.runtime.attachChannels(FakeChannels());
  });

  /// The agent attaches [files] to its answer, as the tools do that make some.
  void attaches(Map<String, List<int>> files, [String answer = 'Here it is.']) {
    final agent = api.phone.runtime.agents.defaultAgent;
    for (final MapEntry(key: name, value: bytes) in files.entries) {
      File('${agent.workspace}/$name')
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes);
    }
    api.phone.model
      ..calls('send_message', {
        'action': 'attach',
        'files': [...files.keys],
      })
      ..says(answer);
  }

  final report = {'report.pdf': List.filled(2048, 7)};
  const named =
      'Here it is.\n\n'
      'report.pdf (2.0 KB) stays on the phone, in the chat with this answer.';

  JsonMap asks(String text, {bool isStream = false}) => {
    'messages': [
      {'role': 'user', 'content': text},
    ],
    if (isStream) 'stream': true,
  };

  String? contentOf(JsonMap completion) =>
      completion.objects('choices').single.object('message')?.str('content');

  String joined(Iterable<JsonMap> events) => [
    for (final event in events)
      for (final choice in event.objects('choices'))
        choice.object('delta')?.str('content') ?? '',
  ].join();

  String? outputOf(JsonMap response) =>
      response.objects('output').last.objects('content').single.str('text');

  Future<String> newSession() async =>
      (await api.post('/api/sessions', {})).json.object('session')!.str('id')!;

  group('an answer names the file that it cannot bring', () {
    test('of a completion', () async {
      attaches(report);
      final reply = await api.post('/v1/chat/completions', asks('The report'));
      expect(contentOf(reply.json), named);
    });

    test('of a streamed completion', () async {
      attaches(report);
      final stream = await api.stream(
        'POST',
        '/v1/chat/completions',
        body: asks('The report', isStream: true),
      );
      await stream.done;
      expect(joined(stream.events), named);
    });

    test('of a response', () async {
      attaches(report);
      final reply = await api.post('/v1/responses', {'input': 'The report'});
      expect(outputOf(reply.json), named);
      final id = reply.json.str('id');
      expect(outputOf((await api.get('/v1/responses/$id')).json), named);
    });

    test('of a streamed response', () async {
      attaches(report);
      final stream = await api.stream(
        'POST',
        '/v1/responses',
        body: {'input': 'The report', 'stream': true},
      );
      await stream.done;
      final deltas = stream.events.where(
        (event) => event.str('type') == 'response.output_text.delta',
      );
      expect(deltas.map((event) => event.str('delta')).join(), named);
      expect(outputOf(stream.events.last.object('response')!), named);
    });

    test('of a run, also after a restart', () async {
      attaches(report);
      final run = (await api.post('/v1/runs', {
        'input': 'The report',
      })).json.str('run_id');
      final stream = await api.stream('GET', '/v1/runs/$run/events');
      await stream.done;
      expect(stream.events.last.str('output'), named);
      await api.restart();
      expect((await api.get('/v1/runs/$run')).json.str('output'), named);
    });

    test('of a chat', () async {
      attaches(report);
      final id = await newSession();
      final reply = await api.post('/api/sessions/$id/chat', {
        'message': 'The report',
      });
      expect(reply.json.object('message')?.str('content'), named);
    });

    test('of a streamed chat', () async {
      attaches(report);
      final id = await newSession();
      final stream = await api.stream(
        'POST',
        '/api/sessions/$id/chat/stream',
        body: {'message': 'The report'},
      );
      await stream.done;
      List<JsonMap> of(String name) => [
        for (final frame in stream.frames)
          if (frame.event == name) tryDecodeJsonObject(frame.data)!,
      ];
      expect(
        of('assistant.delta').map((event) => event.str('delta')).join(),
        named,
      );
      expect(of('assistant.completed').single.str('content'), named);
    });
  });

  test('the name of a file brings no Markdown along', () async {
    attaches({'[x](evil) <b>.pdf': List.filled(5, 7)});
    final reply = await api.post('/v1/chat/completions', asks('The report'));
    expect(
      contentOf(reply.json),
      endsWith(
        'x (evil) b .pdf (5 bytes) stays on the phone, in the chat with this '
        'answer.',
      ),
    );
  });

  test('the agent hears that a file does not reach the program', () async {
    attaches(report);
    await api.post('/v1/chat/completions', asks('The report'));
    final request = api.phone.model.requests.last;
    expect(request.system.full, contains('of a file it gets only the name'));
    final told = api.phone.runtime.sessions
        .messages(
          api.phone.runtime.sessions
              .list(const SessionQuery())
              .sessions
              .single
              .id,
          const MessageQuery(roles: {'tool'}),
        )
        .messages
        .single
        .text;
    expect(told, contains('gets only the name'));
    expect(told, isNot(contains('go to the person')));
  });
}
