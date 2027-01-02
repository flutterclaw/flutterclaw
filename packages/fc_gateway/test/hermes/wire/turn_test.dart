import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart';
import 'package:test/test.dart';

import '../../support/hermes_lab.dart';
import '../../support/recorded_turns.dart';

/// Fields of a Hermes server the phone has nothing to say about.
const Map<String, Set<String>> _unknownHere = {
  'session.info:settings': {'api_mode', 'credential_hint', 'launch_request'},
  'session.usage': {
    'active_subagents',
    'avg_latency_s',
    'compression_count',
    'config_context_length',
    'fallback_model',
    'last_turn_tokens',
    'prompt_cache_miss',
    'rate_limit',
    'tokens_per_s',
  },
  // Where a command runs, for tools that run commands.
  'approval.request': {'boundary', 'runs_on'},
};

/// Fields of the published document that the recorded turns had no use for.
const Map<String, Set<String>> _added = {
  'session.info:settings': {
    'context_length',
    'context_summary_at',
    'execution_generation',
    'revision',
  },
  'tool.complete': {'summary'},
  'message.start': {'user_row_id'},
  'approval.settled': {'reason', 'choice', 'answered_by'},
  'clarify.settled': {'reason', 'answered_by'},
  'request clarify': {'prompt_id'},
  // Its other fields are in approval_rows_test.dart.
  'approval.request': {'tool_name', 'covers'},
};

void main() {
  late Lab lab;
  late Talk client;
  late String id;

  Future<void> open({bool takesRequests = false}) async {
    lab = await Lab.open();
    client = await lab.connect(takesRequests: takesRequests);
    id = await client.create({'source': 'tui'});
    client.frames.clear();
  }

  /// Checks what the client got against a recorded turn of the same kind.
  ///
  /// [without] names an event the runtime has no news for in such a turn.
  void expectLike(String recording, {String? without}) {
    final wanted = [
      for (final beat in recordedTurns()[recording]!)
        if (beat.name != without) beat,
    ];
    final beats = beatsOf(client);
    expect(
      beats.map((beat) => beat.name),
      wanted.map((beat) => beat.name),
      reason: recording,
    );
    for (final (index, beat) in beats.indexed) {
      final original = wanted[index];
      final reason = '$recording, ${beat.name}';
      expect(
        original.keys.difference(beat.keys),
        everyElement(isIn(_unknownHere[beat.name] ?? const <String>{})),
        reason: 'missing in $reason',
      );
      expect(
        beat.keys.difference(original.keys),
        everyElement(isIn(_added[beat.name] ?? const <String>{})),
        reason: 'new in $reason',
      );
      expect(beat.envelope, original.envelope, reason: 'envelope of $reason');
    }
  }

  test('a turn with text', () async {
    await open();
    lab.model.says('Hello there.');
    final end = await client.restOf(await client.submit(id, 'hi', id: 'p1'));
    expectLike('text');
    expect(end.payload.str('text'), 'Hello there.');
    expect(end.payload.object('persisted_turn')!.str('submission_id'), 'p1');
  });

  test('a turn with thoughts', () async {
    await open();
    lab.model.says('Four.', reasoning: 'Two and two.');
    await client.restOf(await client.submit(id, 'What is 2+2?'));
    expectLike('reasoning');
  });

  test('a turn with a tool and words before it', () async {
    await open();
    lab.model
      ..calls('todo_list', const {}, 'Let me look.')
      ..says('Nothing to do.');
    await client.restOf(await client.submit(id, 'What is left?'));
    expectLike('tool');
    final interim = await client.event('message.interim');
    expect(interim.payload.str('text'), 'Let me look.');
  });

  test('spaces and empty lines around what the agent says', () async {
    await open();
    lab.model
      ..calls('todo_list', const {}, 'Let me look. ')
      ..calls('todo_list', const {}, '\n ')
      ..says('\nNothing to do.\n');
    final end = await client.restOf(await client.submit(id, ' What is left? '));
    final interim = client.events.where((e) => e.type == 'message.interim');
    expect(interim.single.payload.str('text'), 'Let me look.');
    expect(end.payload.str('text'), 'Nothing to do.');
    // What people typed stays as it is.
    final stored = await client.call('session.resume', {
      'session_id': id,
      'display_projection': true,
    });
    for (final (rows, text) in [
      ('messages', 'content'),
      ('display_messages', 'text'),
    ]) {
      expect(
        [
          for (final row in stored.objects(rows))
            if (row['role'] != 'tool' && row[text] != '') row[text],
        ],
        [' What is left? ', 'Let me look.', 'Nothing to do.'],
        reason: rows,
      );
    }
  });

  test('words before housekeeping that turn out to be the reply', () async {
    await open();
    lab.model
      ..calls('todo_list', const {}, 'Noted, see you at eight.')
      ..says('');
    final end = await client.restOf(await client.submit(id, 'Dinner at 8'));
    final interim = await client.event('message.interim');
    expect(interim.payload.str('text'), 'Noted, see you at eight.');
    // Clients show it once, so they are told that it is the same text.
    expect(end.payload.str('text'), 'Noted, see you at eight.');
    expect(end.payload['response_previewed'], isTrue);
    expect(end.payload['response_reused'], isTrue);
    lab.model.says('You are welcome.');
    final next = await client.ask(id, 'Thanks');
    expect(next.payload, isNot(contains('response_reused')));
  });

  for (final (choice, recording) in [
    ('once', 'approval'),
    ('deny', 'denial'),
  ]) {
    test('an approval answered with "$choice"', () async {
      await open();
      final mail = lab.addMailTool();
      lab.model
        ..calls('send_mail', {'to': 'Ben'})
        ..says('Done.');
      final receipt = await client.submit(id, 'Write to Ben');
      final asked = await client.event('approval.request');
      expect(asked.payload.str('command'), contains('Ben'));
      final answer = await client.call('approval.respond', {
        'session_id': id,
        'execution_generation': asked.payload['execution_generation'],
        'prompt_id': asked.payload['prompt_id'],
        'choice': choice,
      });
      expect(answer['status'], 'resolved');
      await client.restOf(receipt);
      expectLike(recording);
      expect(mail.calls, hasLength(choice == 'once' ? 1 : 0));
    });
  }

  test('a question as an event', () async {
    await open();
    lab.model
      ..calls('clarify', {
        'questions': [
          {
            'question': 'Which one?',
            'choices': ['red', 'green'],
          },
        ],
      })
      ..says('Green it is.');
    final receipt = await client.submit(id, 'Pick');
    final asked = await client.event('clarify.request');
    await client.call('clarify.respond', {
      'session_id': id,
      'execution_generation': asked.payload['execution_generation'],
      'prompt_id': asked.payload['prompt_id'],
      'answer': 'green',
    });
    await client.restOf(receipt);
    expectLike('clarify');
    final done = await client.event('tool.complete');
    expect('${done.payload['result']}', contains('green'));
  });

  test('several questions as one request', () async {
    await open(takesRequests: true);
    lab.model
      ..calls('clarify', {
        'questions': [
          {'question': 'Which one?'},
          {'question': 'Why?'},
        ],
      })
      ..says('I see.');
    final receipt = await client.submit(
      id,
      'Ask me',
      more: {'clarify_batch': true},
    );
    final asked = await client.serverRequest();
    final questions = asked.object('params')!.objects('questions');
    expect(
      await client.call('clarify.lock', {
        'request_id': asked['id'],
        'question_id': questions.first['qid'],
        'answer': 'red',
      }),
      {
        'status': 'ok',
        'remaining': [questions.last['qid']],
      },
    );
    client.send({
      'jsonrpc': '2.0',
      'id': asked['id'],
      'result': {
        'answers': {
          for (final question in questions) question.str('qid')!: 'red',
        },
      },
    });
    await client.restOf(receipt);
    expectLike('clarify_batch');
  });

  test('the last answer is accepted before the question is closed', () async {
    // A terminal writes the question and its answer into the chat only while
    // it still shows the card.
    await open(takesRequests: true);
    lab.model
      ..calls('clarify', {
        'questions': [
          {'question': 'Which one?'},
        ],
      })
      ..says('I see.');
    final receipt = await client.submit(
      id,
      'Ask me',
      more: {'clarify_batch': true},
    );
    final asked = await client.serverRequest();
    client.frames.clear();
    await client.call('clarify.lock', {
      'request_id': asked['id'],
      'question_id': asked.object('params')!.objects('questions').single['qid'],
      'answer': 'red',
    });
    final done = await client.event('tool.complete');
    expect(done.payload['context'], 'Which one?');
    await client.restOf(receipt);
    expect(client.frames.first.object('result'), {
      'status': 'ok',
      'remaining': isEmpty,
    });
    expect(client.frames[1].object('params')!['type'], 'request.cancel');
  });

  test('a turn the user stops', () async {
    await open();
    lab.model.hangs(first: 'Once upon a time');
    final receipt = await client.submit(id, 'Tell me a story');
    await client.event('message.delta');
    final handle = await client.call('session.interrupt', {
      'session_id': id,
      'execution_generation': 1,
    });
    expect(handle['execution_state'], 'running');
    final end = await client.restOf(receipt);
    // Clients that hear of the end first do not mark the reply as interrupted.
    expect(
      client.frames.indexWhere(
        (frame) => frame.object('result')?['execution_state'] == 'running',
      ),
      lessThan(
        client.frames.indexWhere(
          (frame) => frame.object('params')?['type'] == 'message.complete',
        ),
      ),
    );
    // A stopped call has no numbers.
    expectLike('interrupt', without: 'session.usage');
    expect(end.payload['outcome'], 'cancelled');
    expect(end.payload['status'], 'interrupted');
    expect(end.payload.str('text'), contains('Once upon a time'));
  });

  test('rows say which turn stored them, what failed and that one was '
      'stopped', () async {
    await open();
    lab.model.hangs();
    final receipt = await client.submit(id, 'Look');
    final start = await client.event('message.start');
    final running = await client.call('session.resume', {'session_id': id});
    expect(running['turn_id'], start.payload['turn_id']);
    await client.call('session.interrupt', {
      'session_id': id,
      'execution_generation': 1,
    });
    await client.restOf(receipt);
    final snapshot = await client.call('session.resume', {'session_id': id});
    expect(snapshot['turn_id'], isNull);
    final [said, stopped, toldModel] = snapshot.objects('messages');
    expect(said['id'], start.payload['user_row_id']);
    expect(said['turn_id'], start.payload['turn_id']);
    expect(stopped, {
      ...stopped,
      'role': 'assistant',
      'content': '',
      'turn_id': start.payload['turn_id'],
      'finish_reason': 'interrupted',
      'display_kind': 'hidden',
      'display_metadata': {'interrupted': true},
    });
    // Hermes Desktop takes a hidden prompt with another beginning for a turn of
    // its own.
    expect(toldModel, {
      ...toldModel,
      'role': 'user',
      'content': startsWith('[System:'),
      'turn_id': start.payload['turn_id'],
      'display_kind': 'hidden',
    });
  });

  test('a turn that fails ends once, with words for people', () async {
    await open();
    lab.model.fails(LlmFailure.billing);
    final end = await client.restOf(await client.submit(id, 'hi'));
    expect(end.payload['outcome'], 'failed');
    expect(end.payload['status'], 'error');
    expect(end.payload.str('text'), isNotEmpty);
    expect(
      client.types.where((type) => type == 'message.complete'),
      hasLength(1),
    );
  });

  test('a turn that waits says for what, and when it goes on', () async {
    await open();
    lab.model.otherwise = (request) async* {
      yield const LlmRetrying(
        attempt: 2,
        wait: Duration(minutes: 5),
        error: LlmException(LlmFailure.rateLimit, 'Too many requests'),
      );
      yield* FakeLlm.say('Here it is.')(request);
    };
    await client.restOf(await client.submit(id, 'hi'));
    final payloads = [
      for (final frame in client.frames)
        if (frame.object('params') case final params?)
          if (const {
            'status.update',
            'thinking.delta',
          }.contains(params['type']))
            params.object('payload')!,
    ];
    expect(payloads.first['waits_for'], 'limit');
    expect(payloads.first['retry_at'], isA<double>());
    expect(payloads.last, {'text': ''}, reason: 'the wait is over');
  });

  test('a client that comes during a wait hears of it', () async {
    await open();
    final goesOn = Completer<void>();
    lab.model.otherwise = (request) async* {
      yield const LlmRetrying(
        attempt: 2,
        wait: Duration(minutes: 5),
        error: LlmException(LlmFailure.rateLimit, 'Too many requests'),
      );
      await goesOn.future;
      yield* FakeLlm.hang(partial: 'Here')(request);
    };
    Future<Object?> noticeFor(Talk talk) async {
      final answer = await talk.call('session.resume', {'session_id': id});
      expect(answer, contains('wait_notice'));
      return answer['wait_notice'];
    }

    expect(await noticeFor(client), isNull);
    await client.submit(id, 'hi');
    final line = await client.event(
      'thinking.delta',
      where: (event) => event.payload['text'] != '',
    );
    await client.hangUp();
    final again = await lab.connect();
    expect(await noticeFor(again), line.payload['text']);
    goesOn.complete();
    await again.event('message.delta');
    expect(await noticeFor(again), isNull);
  });

  test('the offset of joined text counts UTF-16 units', () async {
    await open();
    lab.model.says(
      '\u{1F980} Hola, ¿qué tal? \u{1F44B}\u{1F3FD} Bien.',
      chunk: 3,
    );
    final end = await client.restOf(await client.submit(id, 'hola'));
    final text = StringBuffer();
    for (final event in client.events) {
      if (event.type != 'message.delta') continue;
      expect(event.payload['offset'], text.length);
      text.write(event.payload.str('text'));
    }
    expect(text.toString(), end.payload['text']);
  });
}
