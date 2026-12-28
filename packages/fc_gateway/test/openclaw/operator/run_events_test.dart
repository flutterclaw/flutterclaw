import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart' show TurnStarted;
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../../support/pieces.dart';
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

  Future<void> send(String text, {String id = 'r1', Wire? from}) =>
      (from ?? wire).call('chat.send', {
        'sessionKey': 'main',
        'message': text,
        'idempotencyKey': id,
      });

  Future<JsonMap> end(Wire wire, [String id = 'r1']) => wire.event(
    'chat',
    (p) =>
        p['runId'] == id &&
        const {'final', 'aborted', 'error'}.contains(p['state']),
  );

  /// The same steps in both servers have the same marks. Texts that come in
  /// several pieces count once.
  List<String> steps(Iterable<JsonMap> frames) {
    final marks = <String>[];
    for (final frame in frames) {
      final data = frame['payload'] as JsonMap? ?? const {};
      final inner = data['data'] as JsonMap? ?? const {};
      final mark = switch (frame['event']) {
        'chat' when data['replace'] == true => 'chat starts over',
        'chat' => 'chat ${data['state']} ${data['phase'] ?? ''}',
        'agent' => 'agent ${data['stream']} ${inner['phase'] ?? ''}',
        'session.message' => 'message ${(data['message']! as JsonMap)['role']}',
        _ => null,
      };
      // Workspaces and usage are where the servers differ on purpose, and the
      // reference repeats the model at the end.
      if (mark == null ||
          mark.contains('preparing_workspace') ||
          mark.startsWith('agent usage') ||
          (mark == 'agent lifecycle model' &&
              marks.contains('agent lifecycle model'))) {
        continue;
      }
      final isText = mark == 'chat delta ' || mark == 'agent assistant ';
      if (isText && marks.contains(mark)) continue;
      marks.add(mark);
    }
    return marks;
  }

  Iterable<JsonMap> recorded(String name) => [
    for (final line in File(
      '../fc_openclaw/test/fixtures/$name',
    ).readAsLinesSync())
      if (line.trim().isNotEmpty) jsonDecode(line) as JsonMap,
  ];

  test('a run has the steps of the reference, in its order', () async {
    await wire.call('sessions.messages.subscribe', {'key': 'main'});
    model.says('Mock reply to: hello lab one two three', chunk: 4);
    await send('hello lab');
    await end(wire);
    expect(steps(wire.events), steps(recorded('run_text.jsonl')));
  });

  test('both streams share a counter and the text is complete', () async {
    model.says('Hello there, my friend. How are you?', chunk: 5);
    await send('hi');
    final last = await end(wire);
    final chat = wire.eventsOf('chat');
    final agent = wire.eventsOf('agent');
    final numbers = [for (final e in agent) e['seq']! as int];
    expect(numbers, List.generate(numbers.length, (i) => i + 1));
    expect(last['seq'], numbers.last);
    expect(last, {
      'runId': 'r1',
      'sessionKey': 'agent:default:main',
      'agentId': 'default',
      'seq': isA<int>(),
      'state': 'final',
      'stopReason': 'stop',
      'message': {
        'role': 'assistant',
        'content': [
          {'type': 'text', 'text': 'Hello there, my friend. How are you?'},
        ],
        'timestamp': isA<int>(),
      },
    });

    final deltas = [
      for (final e in chat)
        if (e['state'] == 'delta' && e['replace'] != true) e,
    ];
    expect(
      deltas.map((e) => e['deltaText']).join(),
      'Hello there, my friend. How are you?',
    );
    // The first piece goes out at once, the rest is joined.
    expect(deltas.length, inInclusiveRange(2, 4));
    expect(deltas.first, contains('message'));
    expect(deltas.last, isNot(contains('message')));
    final written = [
      for (final e in agent)
        if (e['stream'] == 'assistant') e,
    ];
    expect(written.map((e) => e['seq']), deltas.map((e) => e['seq']));
    expect(
      (written.first['data']! as JsonMap)['text'],
      deltas.first['deltaText'],
    );
    // The text is stored before it is taken back.
    expect(chat[chat.length - 2]['replace'], isTrue);
  });

  test('reasoning comes on the agent stream only', () async {
    await wire.call('sessions.subscribe');
    model.says('Four.', reasoning: 'Two and two.');
    await send('2+2');
    await end(wire);
    final thoughts = [
      for (final e in wire.eventsOf('agent'))
        if (e['stream'] == 'thinking') e['data']! as JsonMap,
    ];
    expect(thoughts.first, {
      'text': 'Two and two.',
      'delta': 'Two and two.',
      'itemId': isA<String>(),
    });
    final stored = wire.eventsOf('session.message').last;
    expect(thoughts.last, {
      'phase': 'persisted',
      'itemId': thoughts.first['itemId'],
      'messageId': stored['messageId'],
      'messageRunId': 'r1',
    });
    expect(jsonEncode(wire.eventsOf('chat')), isNot(contains('Two and two')));
  });

  test('tools are shown to those who asked for them', () async {
    final plain = await lab.operator(seed: 2, caps: const []);
    await wire.call('sessions.subscribe');
    lab.phone.runtime.tools.register(FakeTool('look'));
    model
      ..calls('look', {'at': 'sky'}, 'Let me look.')
      ..says('It is blue.');
    await send('sky?');
    await end(wire);
    await end(plain);

    List<String> streams(Wire wire) => [
      for (final e in wire.eventsOf('agent'))
        if (e['stream'] == 'tool' || e['stream'] == 'item')
          '${e['stream']} ${(e['data']! as JsonMap)['phase']}',
    ];
    expect(streams(wire), [
      'item start',
      'tool start',
      'tool result',
      'item end',
    ]);
    expect(streams(plain), isEmpty);
    final result =
        wire
                .eventsOf('agent')
                .firstWhere(
                  (e) => (e['data']! as JsonMap)['phase'] == 'result',
                )['data']!
            as JsonMap;
    expect(result['toolCallId'], isNotEmpty);
    expect(result['isError'], isFalse);

    // What was said before the call is a message of its own, and the text
    // starts over after it.
    final roles = [
      for (final e in wire.eventsOf('session.message'))
        (e['messageSeq'], (e['message']! as JsonMap)['role']),
    ];
    expect(roles, [
      (1, 'user'),
      (2, 'assistant'),
      (3, 'toolResult'),
      (4, 'assistant'),
    ]);
    final restarts = plain.eventsOf('chat').where((e) => e['replace'] == true);
    expect(restarts, hasLength(2));
    final last = (await end(plain))['message']! as JsonMap;
    expect(jsonEncode(last['content']), contains('It is blue.'));
    expect(jsonEncode(last['content']), isNot(contains('Let me look')));
  });

  test('a message is told again when the words of its voice note are written '
      'down', () async {
    final phone = lab.phone;
    await wire.call('sessions.messages.subscribe', {'key': 'main'});
    model.says('Hi.');
    await send('hi');
    await end(wire);
    final heard = Completer<void>();
    model.media.onTranscribe = (_) async {
      await heard.future;
      return const Transcription('Water the ficus.');
    };
    final gate = model.waits();
    final note = await phone.voiceNote();
    await phone.submit(
      '',
      sessionId: phone.events.whereType<TurnStarted>().single.sessionId,
      attachments: [note],
    );
    bool isUser(JsonMap p) => (p['message']! as JsonMap)['role'] == 'user';
    final first = await wire.event(
      'session.message',
      (p) => p['messageSeq'] == 3 && isUser(p),
    );
    expect(jsonEncode(first['message']), isNot(contains('ficus')));
    heard.complete();
    final again = await wire.event(
      'session.message',
      (p) => jsonEncode(p['message']).contains('Water the ficus.'),
    );
    expect(again['messageId'], first['messageId']);
    expect(again['messageSeq'], first['messageSeq']);
    final [before, after] = [
      for (final p in [first, again]) (p['message']! as JsonMap)['__openclaw'],
    ];
    expect(after, before);
    await gate.reached;
    gate.open();
  });

  test('a stopped run ends once, with what it had said', () async {
    final gate = model.waits(first: 'Once upon');
    await send('story');
    await gate.reached;
    await wire.event('chat', (p) => p['state'] == 'delta');
    final reply = await wire.call('chat.abort', {
      'sessionKey': 'main',
      'runId': 'r1',
    });
    expect(reply, {
      'ok': true,
      'aborted': true,
      'runIds': ['r1'],
    });
    final last = await end(wire);
    expect(last['state'], 'aborted');
    expect(last['stopReason'], 'rpc');
    expect(jsonEncode(last['message']), contains('Once upon'));
    expect(await wire.call('chat.abort', {'sessionKey': 'main'}), {
      'ok': true,
      'aborted': false,
      'runIds': <String>[],
    });
    expect(
      wire.eventsOf('chat').where((e) => e['state'] == 'aborted'),
      hasLength(1),
    );
  });

  test('a run that never started ends as well', () async {
    final gate = model.waits();
    await send('first');
    await gate.reached;
    await send('second', id: 'r2');
    await wire.call('chat.abort', {'sessionKey': 'main', 'runId': 'r2'});
    expect(await end(wire, 'r2'), containsPair('state', 'aborted'));
    gate.open();
    expect(await end(wire), containsPair('state', 'final'));
  });

  test('without a run id everything a client started is stopped', () async {
    final gate = model.waits();
    await send('first');
    await gate.reached;
    await send('second', id: 'r2');
    final reply = await wire.call('chat.abort', {'sessionKey': 'main'});
    expect(reply['runIds'], unorderedEquals(['r1', 'r2']));
    expect(await end(wire), containsPair('state', 'aborted'));
    expect(await end(wire, 'r2'), containsPair('state', 'aborted'));
  });

  test('a path split over pieces never reaches a client', () async {
    final workspace = lab.phone.runtime.agents.defaultAgent.workspace;
    model.answers(
      inPieces(
        'Saved at $workspace/a.txt, as you asked. See $workspace',
        reasoning: 'It goes to $workspace',
        first: 'Saved at '.length + 10,
      ),
    );
    await send('save');
    await end(wire);

    String joined(String stream) => [
      for (final frame in wire.events)
        if (frame['payload']
            case {'stream': final name, 'data': final JsonMap data}
            when name == stream)
          data['delta'] ?? '',
    ].join();
    expect(jsonEncode(wire.events.toList()), isNot(contains(workspace)));
    expect(joined('assistant'), 'Saved at a.txt, as you asked. See .');
    expect(joined('thinking'), 'It goes to .');
  });

  test('a failure says what kind it is, without internals', () async {
    model.fails(LlmFailure.contextOverflow);
    await send('long');
    final last = await end(wire);
    expect(last['state'], 'error');
    expect(last['errorMessage'], isA<String>());
    expect(last['errorKind'], 'context_length');
    expect((last['errorDetail']! as JsonMap)['provider'], 'fake');
    expect(jsonEncode(last), isNot(contains(lab.phone.home)));
  });

  test('two clients see the same run', () async {
    final other = await lab.operator(seed: 2);
    model.says('Hello you two.', chunk: 5);
    await send('hi');
    final ends = [await end(wire), await end(other)];
    expect(ends.first, ends.last);
    expect(
      other.eventsOf('chat').firstWhere((e) => e['state'] == 'delta'),
      contains('message'),
    );
  });

  test('a run begun in the app is shown too', () async {
    model.says('Hi.');
    final session = await lab.phone.newSession();
    await lab.phone.submit('hello', sessionId: session.id);
    final last = await wire.event('chat', (p) => p['state'] == 'final');
    expect(last['sessionKey'], 'agent:default:app:${session.id}');
  });

  test('who comes back finds the run where it is', () async {
    final gate = model.waits(first: 'Once upon ', then: 'a time.');
    await send('story');
    await gate.reached;
    await wire.close();
    await wire.closed;

    final back = await lab.operator();
    final history = await back.call('chat.history', {'sessionKey': 'main'});
    expect(history['inFlightRun'], {
      'runId': 'r1',
      'text': 'Once upon ',
      'startedAt': isA<int>(),
      'events': <Object?>[],
    });
    expect((history['sessionInfo']! as JsonMap)['activeRunIds'], ['r1']);
    gate.open();
    final delta = await back.event('chat', (p) => p['state'] == 'delta');
    // It has not seen the beginning, so it gets the whole text.
    expect(jsonEncode(delta['message']), contains('Once upon a time.'));
    expect(jsonEncode(await end(back)), contains('Once upon a time.'));
    final after = await back.call('chat.history', {'sessionKey': 'main'});
    expect(after, isNot(contains('inFlightRun')));
  });

  test('clients that only want their chat are spared the rest', () async {
    final focused = await lab.operator(
      seed: 2,
      caps: const ['session-scoped-events'],
    );
    await focused.call('sessions.messages.subscribe', {'key': 'other'});
    model.says('Hello.');
    await send('hi');
    await end(focused);
    final states = focused.eventsOf('chat').map((e) => e['state']);
    expect(states, isNot(contains('delta')));
    expect(states, contains('final'));
    expect(focused.eventsOf('session.message'), isEmpty);
  });

  test('who may not read gets nothing', () async {
    final pairing = await lab.operator(
      seed: 2,
      scopes: const ['operator.pairing'],
    );
    model.says('Secret.');
    await send('hi');
    await end(wire);
    await pairing.ask('health');
    expect(pairing.eventsOf('chat'), isEmpty);
    expect(pairing.eventsOf('agent'), isEmpty);
  });

  test('a client that does not read is let go, the others stay', () async {
    model.says('Hi.');
    await send('hi');
    await end(wire);
    final stalled = await lab.operator(seed: 2);
    final connections = lab.gateway.context.connections;
    expect(connections.all, hasLength(2));
    stalled.stall();
    final text = 'x' * (2 << 20);
    for (var i = 0; i < 20 && connections.all.length > 1; i++) {
      await wire.call('chat.inject', {'sessionKey': 'main', 'message': text});
    }
    expect(connections.all, hasLength(1));
    model.says('Still here.');
    await send('hello?', id: 'r2');
    await end(wire, 'r2');
  });
}
