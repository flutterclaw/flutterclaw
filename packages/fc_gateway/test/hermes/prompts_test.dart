import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../support/hermes_lab.dart';

void main() {
  late Lab lab;
  late Talk client;
  late String id;

  setUp(() async {
    lab = await Lab.open();
    client = await lab.connect();
    id = await client.create();
  });

  /// What the model was asked last, as text.
  String lastPrompt() => lab.model.requests.last.messages
      .where((message) => message.role.name == 'user')
      .last
      .text;

  String wordsOf(Iterable<ContentPart> parts) => [
    for (final part in parts)
      switch (part) {
        TextPart(:final text) => text,
        ToolResultPart(:final parts) => wordsOf(parts),
        _ => '',
      },
  ].join('\n');

  /// Everything the model was told with its last call.
  String allTold() => [
    for (final message in lab.model.requests.last.messages)
      wordsOf(message.parts),
  ].join('\n');

  test(
    'a chat in which the agent speaks first is a turn that nobody typed',
    () async {
      lab.model.says('Hello. What may I call you?');
      final prompts = lab.phone.runtime.prompts;
      final beginning = (await prompts.beginFirstConversation('default'))!;
      await lab.phone.endOf(beginning);
      final chat = beginning.sessionId;
      final page = await client.call('session.resume', {'session_id': chat});
      final rows = [
        for (final row in (page['messages']! as List).cast<JsonMap>())
          (row['role'], row['display_kind']),
      ];
      expect(rows, [('user', 'hidden'), ('assistant', null)]);
      lab.model.says('Nice to meet you, Ana.');
      final answer = await client.submit(chat, 'I am Ana', id: 'p1');
      expect(
        (await client.endOf(answer)).payload['text'],
        'Nice to meet you, Ana.',
      );
    },
  );

  group('prompt.submit', () {
    test('runs a prompt once, however often it is sent', () async {
      lab.model.says('Hello.');
      final first = await client.submit(id, 'hi', id: 'p1');
      final again = await client.submit(id, 'hi', id: 'p1');
      expect(again['admission_id'], first['admission_id']);
      await client.endOf(first);
      final late = await client.submit(id, 'hi', id: 'p1');
      expect(late['admission_id'], first['admission_id']);
      expect(late['status'], 'terminal');
      expect(late['outcome'], 'completed');
      expect(lab.model.requests, hasLength(1));
      final other = await client.refusalOf('prompt.submit', {
        'session_id': id,
        'text': 'something else',
        'submission_id': 'p1',
      });
      expect(other.reason, 'admission_conflict');
    });

    test('waits in line behind a turn, and is told so', () async {
      final gate = lab.model.waits(then: 'One.');
      lab.model.says('Two.');
      final first = await client.submit(id, 'one');
      await gate.reached;
      final second = await client.submit(id, 'two', more: {'queued': true});
      expect(second['status'], 'queued');
      final state = await client.event(
        'session.info',
        where: (event) => event.payload.list('pending').length == 2,
      );
      expect(state.payload.objects('pending').map((row) => row['status']), [
        'started',
        'queued',
      ]);
      gate.open();
      await client.endOf(first);
      expect((await client.endOf(second)).payload['text'], 'Two.');
    });

    test('takes the place of a turn that it names', () async {
      lab.model
        ..hangs(first: 'I will')
        ..says('New.');
      final first = await client.submit(id, 'one');
      await client.event('message.delta');
      final second = await client.submit(
        id,
        'two',
        more: {'interrupt_admission_id': first['admission_id']},
      );
      expect((await client.endOf(first)).payload['outcome'], 'cancelled');
      expect((await client.endOf(second)).payload['text'], 'New.');
    });

    test('uses another model for one turn', () async {
      lab.model
        ..says('One.')
        ..says('Two.');
      await client.ask(
        id,
        'hi',
        more: {
          'model_override': {'model': 'other-model', 'provider': 'fake'},
        },
      );
      expect(lab.model.requests.last.models.first.model, 'other-model');
      await client.ask(id, 'hi');
      expect(lab.model.requests.last.models.first.model, 'fake-model');
    });

    test('refuses what it cannot do instead of ignoring it', () async {
      final wrong = <(JsonMap, String)>[
        ({'text': 5}, 'invalid_params'),
        ({'text': ''}, 'invalid_params'),
        ({'submission_id': ''}, 'invalid_params'),
        ({'observe_computer': true}, 'invalid_params'),
        ({'unattended': true}, 'invalid_params'),
        ({'goal_resume': 'g'}, 'unsupported_control'),
        ({'surface': 'toaster'}, 'invalid_params'),
        ({'hud_origin': true}, 'invalid_params'),
        (
          {
            'attachments': ['nowhere'],
          },
          'invalid_params',
        ),
        ({'colour': 'red'}, 'invalid_params'),
        ({'session_id': 'nothing'}, 'permission_denied'),
        ({'interrupt_admission_id': 'x', 'queued': true}, 'invalid_params'),
      ];
      for (final (change, reason) in wrong) {
        final refused = await client.refusalOf('prompt.submit', {
          'session_id': id,
          'text': 'hi',
          'submission_id': newUuid(),
          ...change,
        });
        expect(refused.reason, reason, reason: '$change: $refused');
      }
      expect(lab.model.requests, isEmpty);
      final stranger = await lab.connect();
      final refused = await stranger.refusalOf('prompt.submit', {
        'session_id': id,
        'text': 'hi',
        'submission_id': 'x',
      });
      expect(refused.data['field'], 'subscription');
    });
  });

  test('prompt.receipt brings the answer when it is there', () async {
    final gate = lab.model.waits(then: 'The answer.\n');
    final receipt = await client.submit(id, 'hi');
    await gate.reached;
    final params = {
      'session_id': id,
      'admission_id': receipt['admission_id'],
      'include_result': true,
    };
    final early = await client.call('prompt.receipt', params);
    expect(early['status'], 'started');
    expect(early.containsKey('result'), isFalse);
    gate.open();
    await client.endOf(receipt);
    final late = await client.call('prompt.receipt', params);
    expect(late['status'], 'terminal');
    expect(late.object('result')!.str('final_response'), 'The answer.');
    final refused = await client.refusalOf('prompt.receipt', {
      'session_id': id,
      'admission_id': 'nothing',
    });
    expect(refused.reason, 'not_found');
  });

  group('prompt.cancel', () {
    test('withdraws a prompt that waits, and everybody hears of it', () async {
      final gate = lab.model.waits();
      final first = await client.submit(id, 'one');
      await gate.reached;
      final second = await client.submit(id, 'two', id: 'p2');
      final receipt = await client.call('prompt.cancel', {
        'session_id': id,
        'input_id': 'p2',
      });
      expect(receipt['admission_id'], second['admission_id']);
      expect(receipt['outcome'], 'cancelled');
      expect((await client.endOf(second)).payload['outcome'], 'cancelled');
      gate.open();
      expect((await client.endOf(first)).payload['outcome'], 'completed');
      expect(lab.model.requests, hasLength(1));
    });

    test('that overtakes its prompt wins', () async {
      final receipt = await client.call('prompt.cancel', {
        'session_id': id,
        'input_id': 'late',
      });
      expect(receipt['outcome'], 'cancelled');
      final prompt = await client.submit(id, 'never', id: 'late');
      expect(prompt['outcome'], 'cancelled');
      await pumpEventQueue();
      expect(lab.model.requests, isEmpty);
    });

    test('stops the turn when its prompt runs already', () async {
      lab.model.hangs(first: 'I');
      final receipt = await client.submit(id, 'one', id: 'p1');
      await client.event('message.delta');
      await client.call('prompt.cancel', {'session_id': id, 'input_id': 'p1'});
      expect((await client.endOf(receipt)).payload['outcome'], 'cancelled');
    });

    test('takes a list, and starts nothing in between', () async {
      lab.model.hangs(first: 'I');
      final first = await client.submit(id, 'one', id: 'p1');
      await client.event('message.delta');
      final second = await client.submit(id, 'two', id: 'p2');
      final third = await client.submit(id, 'three', id: 'p3');
      final answer = await client.call('prompt.cancel', {
        'session_id': id,
        'input_ids': ['p1', 'p2', 'unknown'],
        'admission_ids': [third['admission_id']],
      });
      expect(answer['cancelled_input_ids'], containsAll(['p2', 'unknown']));
      for (final receipt in [first, second, third]) {
        expect((await client.endOf(receipt)).payload['outcome'], 'cancelled');
      }
      expect(lab.model.requests, hasLength(1));
    });
  });

  group('message.complete', () {
    test('says which limit ended the turn', () async {
      lab.phone.runtime.tools.register(FakeTool('look'));
      final short = await client.create({'max_turns': 1});
      lab.model
        ..calls('look')
        ..says('That is how far I got.');
      final end = await client.ask(short, 'Go');
      expect(end.payload['status'], 'complete');
      expect(end.payload['stop_reason'], 'max_turn_requests');
      lab.model.says('Done.');
      final usual = await client.ask(id, 'Go');
      expect(usual.payload, isNot(contains('stop_reason')));
      expect(usual.payload, isNot(contains('silent')));
    });

    test('is silent when the agent has nothing to say', () async {
      lab.model.says('[SILENT]');
      final end = await client.ask(id, 'x', more: {'display_kind': 'hidden'});
      expect(end.payload['text'], '');
      expect(end.payload['silent'], isTrue);
    });

    test('is not silent when the agent gave a file without a word', () async {
      final file = await lab.phone.runtime.media.import(
        Stream.value(utf8.encode('hello')),
        name: 'notes.txt',
        mimeType: 'text/plain',
      );
      final part = MediaPart(
        mimeType: file.mimeType,
        blob: file.blob,
        name: file.name,
      );
      lab.phone.runtime.tools.register(
        FakeTool(
          'give',
          handler: (_, _) async =>
              ToolResult(text: 'sent', media: [part], isForUser: true),
        ),
      );
      lab.model
        ..calls('give')
        ..says('[SILENT]');
      final end = await client.ask(id, 'Send me the notes');
      expect(end.payload['text'], contains('notes.txt'));
      expect(end.payload, isNot(contains('silent')));
    });
  });

  test('a prompt that nobody typed is a prompt', () async {
    final ready = client.events.first;
    expect(ready.type, 'gateway.ready');
    expect(ready.payload['automatic_turns'], isTrue);
    lab.model.says('On it.');
    final end = await client.ask(id, 'Go on', more: {'automatic': true});
    expect(end.payload['text'], 'On it.');
  });

  group('session.interrupt', () {
    test('names the turn that runs, except to apps that misread it', () async {
      lab.model
        ..says('One.')
        ..hangs(first: 'Two');
      await client.ask(id, 'one');
      await client.submit(id, 'two');
      await client.event(
        'message.delta',
        where: (event) => event.payload['text'] == 'Two',
      );
      Future<void> isNamedTo(Talk talk, bool isNamed, String why) async {
        final late = <String, JsonMap>{
          'session.interrupt': {},
          'session.steer': {'text': 'x'},
          'session.redirect': {'text': 'x'},
          'approval.respond': {'prompt_id': 'gone', 'choice': 'once'},
          'clarify.respond': {'prompt_id': 'gone', 'answer': 'x'},
        };
        await talk.call('session.resume', {'session_id': id});
        for (final MapEntry(key: method, value: more) in late.entries) {
          final refused = await talk.refusalOf(method, {
            'session_id': id,
            'execution_generation': 1,
            ...more,
          });
          expect(refused.data['field'], 'execution_generation');
          expect(
            refused.data['execution_generation'],
            isNamed ? 2 : isNull,
            reason: '$why, $method',
          );
        }
      }

      await isNamedTo(client, true, 'said nothing');
      for (final (kind, takesRequests, isNamed) in [
        ('desktop', false, false),
        ('webapp', true, false),
        (null, true, false),
        ('cli', true, true),
        ('mobile', true, true),
      ]) {
        final talk = await lab.connect(
          kind: kind,
          takesRequests: takesRequests,
        );
        await isNamedTo(talk, isNamed, '$kind');
        final hello = await talk.call('client.hello', {
          'capabilities': {'control_refusal_generation': true},
        });
        expect(
          hello.object('capabilities_result')!['control_refusal_generation'],
          isTrue,
        );
        await isNamedTo(talk, true, '$kind that declared it');
      }
    });

    test('names the turn, so a late tap stops nothing', () async {
      lab.model
        ..says('One.')
        ..hangs(first: 'Two');
      await client.ask(id, 'one');
      final receipt = await client.submit(id, 'two');
      await client.event(
        'message.delta',
        where: (event) => event.payload['text'] == 'Two',
      );
      final late = await client.refusalOf('session.interrupt', {
        'session_id': id,
        'execution_generation': 1,
      });
      expect(late.code, 4001);
      expect(late.reason, 'stale_generation');
      await client.call('session.interrupt', {
        'session_id': id,
        'execution_generation': 2,
      });
      await client.restOf(receipt);
      // Named again when it is over, it is no mistake.
      final handle = await client.call('session.interrupt', {
        'session_id': id,
        'execution_generation': 2,
      });
      expect(handle['execution_state'], isNot('running'));
    });

    test('is answered well before the end of the turn is told', () async {
      lab.model.hangs(first: 'I');
      final receipt = await client.submit(id, 'one');
      await client.event('message.delta');
      final since = Stopwatch()..start();
      final answer = await client.call('session.interrupt', {
        'session_id': id,
        'execution_generation': 1,
      });
      expect(answer['execution_state'], 'running');
      await client.endOf(receipt);
      // The terminal client of Hermes shows "[interrupted]" only when the two
      // do not reach it in one piece. A timer may be early by a millisecond.
      expect(since.elapsedMilliseconds, greaterThanOrEqualTo(55));
    });

    test('can hold what waits until the user lets it go', () async {
      lab.model
        ..hangs(first: 'I')
        ..says('Two.');
      final first = await client.submit(id, 'one');
      await client.event('message.delta');
      final second = await client.submit(id, 'two');
      await client.call('session.interrupt', {
        'session_id': id,
        'execution_generation': 1,
        'hold_queue': true,
      });
      await client.endOf(first);
      await client.event(
        'session.info',
        where: (event) => event.payload['queue_held'] == true,
      );
      expect(lab.model.requests, hasLength(1));
      await client.call('prompt.resume_queue', {'session_id': id});
      expect((await client.endOf(second)).payload['text'], 'Two.');
    });
  });

  group('a waiting prompt goes next', () {
    test('when a client asks for it, and stops the turn before it', () async {
      lab.model
        ..hangs(first: 'I')
        ..says('Three.')
        ..says('Two.');
      final first = await client.submit(id, 'one');
      await client.event('message.delta');
      final second = await client.submit(id, 'two');
      final third = await client.submit(id, 'three');
      final state = await client.call('session.resume', {'session_id': id});
      expect(
        [
          for (final row in (state['pending']! as List).cast<JsonMap>())
            (row['text'], '${row['controls']}'),
        ],
        [('one', '[]'), ('two', '[send_next]'), ('three', '[send_next]')],
      );
      final receipt = await client.call('prompt.send_queued_next', {
        'session_id': id,
        'admission_id': third['admission_id'],
      });
      expect(receipt['admission_id'], third['admission_id']);
      await client.endOf(first);
      expect((await client.endOf(third)).payload['text'], 'Three.');
      expect((await client.endOf(second)).payload['text'], 'Two.');
      final late = await client.refusalOf('prompt.send_queued_next', {
        'session_id': id,
        'admission_id': third['admission_id'],
      });
      expect(late.reason, 'admission_started');
    });
  });

  group('corrections', () {
    test('steering reaches the model before its next step', () async {
      final mail = lab.addMailTool();
      lab.model
        ..calls('send_mail', {'to': 'Ben'})
        ..says('Done.');
      final receipt = await client.submit(id, 'Write to Ben');
      final asked = await client.event('approval.request');
      final answer = await client.call('session.steer', {
        'session_id': id,
        'execution_generation': 1,
        'text': 'Be brief',
      });
      expect(answer['status'], 'queued');
      expect(answer['text'], 'Be brief');
      // The row the note becomes is known by it, not by its words.
      final submission = answer['submission_id'];
      expect(submission, isA<String>());
      await client.call('approval.respond', {
        'session_id': id,
        'execution_generation': 1,
        'prompt_id': asked.payload['prompt_id'],
        'choice': 'once',
      });
      await client.endOf(receipt);
      expect(mail.calls, hasLength(1));
      expect(allTold(), contains('Be brief'));
      final resumed = await client.call('session.resume', {'session_id': id});
      final note = (resumed['messages']! as List<Object?>)
          .map((row) => row! as Map<String, Object?>)
          .singleWhere((row) => row['display_kind'] == 'steer');
      expect(note['display_metadata'], {
        'submission_id': submission,
        'presentation': 'user',
      });
    });

    test('redirecting drops the answer and starts over', () async {
      lab.model
        ..hangs(first: 'The capital of France')
        ..says('Berlin.');
      final receipt = await client.submit(id, 'Capital?');
      await client.event('message.delta');
      final answer = await client.call('session.redirect', {
        'session_id': id,
        'execution_generation': 1,
        'text': 'I meant Germany',
      });
      expect(answer['status'], 'redirected');
      final end = await client.endOf(receipt);
      expect(end.payload['text'], contains('Berlin.'));
      expect(lastPrompt(), contains('I meant Germany'));
    });

    test(
      'are refused without a turn, for another turn and with files',
      () async {
        for (final method in ['session.steer', 'session.redirect']) {
          final idle = await client.call(method, {
            'session_id': id,
            'execution_generation': 0,
            'text': 'x',
          });
          expect(idle['status'], 'rejected', reason: method);
          expect(idle['delivered'], isFalse);
          final stale = await client.refusalOf(method, {
            'session_id': id,
            'execution_generation': 4,
            'text': 'x',
          });
          expect(stale.reason, 'stale_generation');
          final files = await client.refusalOf(method, {
            'session_id': id,
            'execution_generation': 0,
            'text': 'x',
            'attachments': [
              {'kind': 'image', 'path': '/x'},
            ],
          });
          expect(files.code, 4001);
        }
      },
    );
  });

  test('a turn that was killed while a tool did something is never run again '
      'by itself', () async {
    final started = Completer<void>();
    lab.phone.runtime.tools.register(
      FakeTool(
        'send_mail',
        risk: ToolRisk.outbound,
        handler: (_, context) {
          started.complete();
          return context.cancel.race(Completer<ToolResult>().future);
        },
      ),
    );
    lab.model.calls('send_mail');
    final receipt = await client.submit(id, 'one');
    final asked = await client.event('approval.request');
    await client.call('approval.respond', {
      'session_id': id,
      'execution_generation': 1,
      'prompt_id': asked.payload['prompt_id'],
      'choice': 'once',
    });
    await started.future;
    await lab.reopen(isCrash: true);
    final back = await lab.connect();
    final snapshot = await back.call('session.resume', {'session_id': id});
    expect(snapshot['running'], isFalse);
    expect(snapshot['authority_epoch'], 2);
    final [row] = snapshot.objects('pending');
    expect(row['status'], 'unknown');
    expect(row['admission_id'], receipt['admission_id']);
    final settled = await back.call('prompt.resolve_unknown', {
      'session_id': id,
      'admission_id': row['admission_id'],
      'execution_generation': row['execution_generation'],
    });
    expect(settled['status'], 'terminal');
    expect(lab.model.requests, hasLength(1));
  });
}
