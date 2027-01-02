import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/api/api_call.dart';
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

  group('a small picture is inside the answer', () {
    List<int> picture([int size = 300]) =>
        List.filled(size, 7)
          ..setAll(0, const [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
    String shownAs(String name, List<int> bytes) =>
        '![$name](data:image/png;base64,${base64.encode(bytes)})';
    String line(String name, String size) =>
        '$name ($size) stays on the phone, in the chat with this answer.';

    final cat = picture();
    final shown = 'Here it is.\n\n${shownAs('cat.png', cat)}';
    final onlyNamed = 'Here it is.\n\n${line('cat.png', '300 bytes')}';

    test('of a completion, and the chat goes on without its letters', () async {
      for (final isStream in [false, true]) {
        attaches({'cat.png': cat});
        final question = isStream ? 'A cat' : 'My cat';
        final String? answer;
        if (isStream) {
          final stream = await api.stream(
            'POST',
            '/v1/chat/completions',
            body: asks(question, isStream: true),
          );
          await stream.done;
          answer = joined(stream.events);
        } else {
          final body = asks(question);
          answer = contentOf(
            (await api.post('/v1/chat/completions', body)).json,
          );
        }
        expect(answer, shown);

        final sessions = api.phone.runtime.sessions;
        final before = sessions.list(const SessionQuery()).total;
        api.phone.model.says('You are welcome.');
        await api.post('/v1/chat/completions', {
          'messages': [
            {'role': 'user', 'content': question},
            {'role': 'assistant', 'content': answer},
            {'role': 'user', 'content': 'Thanks'},
          ],
        });
        expect(sessions.list(const SessionQuery()).total, before);
      }
    });

    test('and is no letters for the agent when a chat comes from '
        'elsewhere', () async {
      api.phone.model.says('You are welcome.');
      await api.post('/v1/chat/completions', {
        'messages': [
          {'role': 'user', 'content': 'A cat'},
          {'role': 'assistant', 'content': shown},
          {'role': 'user', 'content': 'Thanks'},
        ],
      });
      final session = api.phone.runtime.sessions
          .list(const SessionQuery())
          .sessions
          .single;
      final rows = api.phone.runtime.sessions
          .messages(session.id, const MessageQuery())
          .messages;
      expect(rows[1].text, 'Here it is.\n\n[picture]');
    });

    test('of a response, and only its name is kept', () async {
      attaches({'cat.png': cat});
      final reply = await api.post('/v1/responses', {'input': 'A cat'});
      expect(outputOf(reply.json), shown);
      final id = reply.json.str('id');
      expect(outputOf((await api.get('/v1/responses/$id')).json), onlyNamed);
    });

    test('of a streamed response, as large as the stream may hold', () async {
      for (final (size, fits) in [(580000, true), (600000, false)]) {
        final bytes = picture(size);
        attaches({'cat.png': bytes});
        final stream = await api.stream(
          'POST',
          '/v1/responses',
          body: {'input': 'A cat of $size', 'stream': true},
        );
        await stream.done;
        final response = stream.events.last.object('response')!;
        expect(
          outputOf(response) == 'Here it is.\n\n${shownAs('cat.png', bytes)}',
          fits,
        );
        expect(stream.raw.length, lessThan(4 << 20));
        final kept = await api.get('/v1/responses/${response.str('id')}');
        expect(
          outputOf(kept.json),
          'Here it is.\n\n${line('cat.png', fits ? '566.4 KB' : '585.9 KB')}',
        );
      }
    });

    test('of the last event of a run, and its state has the name', () async {
      attaches({'cat.png': cat});
      final run = (await api.post('/v1/runs', {
        'input': 'A cat',
      })).json.str('run_id');
      final stream = await api.stream('GET', '/v1/runs/$run/events');
      await stream.done;
      expect(stream.events.last.str('output'), shown);
      final status = await api.get('/v1/runs/$run');
      expect(status.json.str('output'), onlyNamed);
    });

    test('of a chat', () async {
      final id = await newSession();
      attaches({'cat.png': cat});
      final reply = await api.post('/api/sessions/$id/chat', {
        'message': 'A cat',
      });
      expect(reply.json.object('message')?.str('content'), shown);
      attaches({'cat.png': cat});
      final stream = await api.stream(
        'POST',
        '/api/sessions/$id/chat/stream',
        body: {'message': 'Again'},
      );
      await stream.done;
      final completed = stream.frames.singleWhere(
        (frame) => frame.event == 'assistant.completed',
      );
      expect(tryDecodeJsonObject(completed.data)?.str('content'), shown);
    });

    test('three at most, and none that is large', () async {
      final files = {
        'large.png': picture((1 << 20) + 1),
        for (var i = 1; i <= 4; i++) '$i.png': picture(100 + i),
      };
      attaches(files);
      final reply = await api.post('/v1/chat/completions', asks('Cats'));
      expect(
        contentOf(reply.json),
        [
          'Here it is.',
          line('large.png', '1.0 MB'),
          for (var i = 1; i <= 3; i++) shownAs('$i.png', files['$i.png']!),
          line('4.png', '104 bytes'),
        ].join('\n\n'),
      );
    });

    test('unless the chat has become long: a request that the phone refuses '
        'would end it', () async {
      attaches({'cat.png': cat});
      final reply = await api.post('/v1/chat/completions', {
        ...asks('A cat'),
        'metadata': 'x' * (maxApiBodyBytes ~/ 2),
      });
      expect(contentOf(reply.json), onlyNamed);
    });

    test('unless its file is gone', () async {
      attaches({'cat.png': cat});
      api.phone.runtime.events.listen((event) {
        if (event is! TurnCompleted) return;
        for (final file in event.media) {
          File(file.blob.path).deleteSync();
        }
      });
      final reply = await api.post('/v1/chat/completions', asks('A cat'));
      expect(contentOf(reply.json), onlyNamed);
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
    expect(request.system.full, contains('it gets only the name'));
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
    expect(told, contains('it gets only the name'));
    expect(told, isNot(contains('go to the person')));
  });
}
