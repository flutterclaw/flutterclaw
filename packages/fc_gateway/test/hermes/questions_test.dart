import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart' show ShiftedClock;
import 'package:test/test.dart';

import '../support/hermes_lab.dart';

void main() {
  late Lab lab;
  late Talk client;
  late String id;
  late ShiftedClock clock;

  setUp(() async {
    clock = ShiftedClock();
    lab = await Lab.open(clock: clock);
    client = await lab.connect();
    id = await client.create();
  });

  JsonMap answer(EventFrame asked, JsonMap more) => {
    'session_id': id,
    'execution_generation': asked.payload['execution_generation'],
    'prompt_id': asked.payload['prompt_id'],
    ...more,
  };

  Future<(JsonMap, EventFrame)> askApproval() async {
    lab.addMailTool();
    lab.model
      ..calls('send_mail', {'to': 'Ben'})
      ..says('Done.');
    final receipt = await client.submit(id, 'Write to Ben');
    return (receipt, await client.event('approval.request'));
  }

  Future<(JsonMap, EventFrame)> askQuestion() async {
    lab.model
      ..calls('clarify', {
        'questions': [
          {
            'question': 'Which one?',
            'choices': ['red', 'green'],
          },
        ],
      })
      ..says('Fine.');
    final receipt = await client.submit(id, 'Pick');
    return (receipt, await client.event('clarify.request'));
  }

  group('approvals', () {
    test('the first answer wins, on every screen', () async {
      final other = await lab.connect();
      await other.call('session.resume', {'session_id': id});
      final (receipt, asked) = await askApproval();
      final seen = await other.event('approval.request');
      expect(seen.payload, asked.payload);
      expect(
        await other.call('approval.respond', answer(asked, {'choice': 'deny'})),
        containsPair('status', 'resolved'),
      );
      final settled = await client.event('approval.settled');
      expect(settled.payload, {
        'prompt_id': asked.payload['prompt_id'],
        'execution_generation': 1,
        'reason': 'resolved',
        'choice': 'deny',
        'answered_by': isNotEmpty,
      });
      await other.event('approval.settled');
      final late = await client.call(
        'approval.respond',
        answer(asked, {'choice': 'once'}),
      );
      expect(late['status'], 'already_resolved');
      await client.endOf(receipt);
    });

    test('an open question waits for a client that comes later', () async {
      final (receipt, asked) = await askApproval();
      await client.hangUp();
      final second = await lab.connect();
      final snapshot = await second.call('session.resume', {'session_id': id});
      final row = snapshot.objects('prompts').single;
      expect(row['prompt_id'], asked.payload['prompt_id']);
      expect(row['command'], asked.payload['command']);
      final pending = await second.call('approval.pending', {'session_id': id});
      expect(pending.objects('approvals'), hasLength(1));
      await second.call('approval.respond', answer(asked, {'choice': 'once'}));
      expect((await second.endOf(receipt)).payload['text'], 'Done.');
    });

    test('is for this session, this turn and a choice that exists', () async {
      final (_, asked) = await askApproval();
      final wrong = <(JsonMap, String)>[
        ({'execution_generation': 7}, 'stale_generation'),
        ({'choice': 'maybe'}, 'invalid_params'),
        ({'prompt_id': ''}, 'invalid_params'),
        (
          {
            'include': [1],
          },
          'invalid_params',
        ),
        ({'execution_generation': 'one'}, 'invalid_params'),
      ];
      for (final (change, reason) in wrong) {
        final refused = await client.refusalOf(
          'approval.respond',
          answer(asked, {'choice': 'once', ...change}),
        );
        expect(refused.reason, reason, reason: '$change');
      }
      // An answer to a question that is gone is no mistake.
      expect(
        await client.call(
          'approval.respond',
          answer(asked, {'choice': 'once', 'prompt_id': 'nothing'}),
        ),
        {'status': 'already_resolved', 'prompt_id': 'nothing'},
      );
      final stranger = await lab.connect();
      final refused = await stranger.refusalOf(
        'approval.respond',
        answer(asked, {'choice': 'once'}),
      );
      expect(refused.reason, 'permission_denied');
      expect(client.types, isNot(contains('approval.settled')));
    });

    test('a stop takes the question back', () async {
      final (receipt, asked) = await askApproval();
      await client.call('session.interrupt', {
        'session_id': id,
        'execution_generation': 1,
      });
      final settled = await client.event('approval.settled');
      expect(settled.payload, {
        'prompt_id': asked.payload['prompt_id'],
        'execution_generation': 1,
        'reason': 'interrupted',
      });
      expect((await client.endOf(receipt)).payload['outcome'], 'cancelled');
      final late = await client.call(
        'approval.respond',
        answer(asked, {'choice': 'once'}),
      );
      expect(late['status'], isNot('resolved'));
    });
  });

  group('questions', () {
    test('a client that takes no requests answers with a call', () async {
      final (receipt, asked) = await askQuestion();
      expect(asked.payload['choices'], ['red', 'green']);
      final done = await client.call(
        'clarify.respond',
        answer(asked, {'answer': 'something else'}),
      );
      expect(done['status'], 'resolved');
      await client.endOf(receipt);
      final result = await client.event('tool.complete');
      expect('${result.payload['result']}', contains('something else'));
    });

    /// Two questions of a prompt sent by a client that shows both together.
    Future<(Talk, JsonMap, JsonMap)> askTogether() async {
      await client.hangUp();
      final desktop = await lab.connect(takesRequests: true);
      await desktop.call('session.resume', {'session_id': id});
      lab.model
        ..calls('clarify', {
          'questions': [
            {'question': 'Which one?'},
            {'question': 'Why?'},
          ],
        })
        ..says('Fine.');
      final receipt = await desktop.submit(
        id,
        'Ask me',
        more: {'clarify_batch': true},
      );
      return (desktop, receipt, await desktop.serverRequest());
    }

    List<String> idsOf(JsonMap request) => [
      for (final question in request.object('params')!.objects('questions'))
        question.str('qid')!,
    ];

    JsonMap reply(JsonMap request, Map<String, String> answers) => {
      'jsonrpc': '2.0',
      'id': request['id'],
      'result': {'answers': answers},
    };

    test('are offered in the form each client can answer', () async {
      final (desktop, receipt, request) = await askTogether();
      final [first, second] = idsOf(request);
      expect(desktop.types, isNot(contains('clarify.request')));
      final prompt = lab.phone.runtime.interactions.open(sessionId: id).single;
      expect(request.object('params')!['prompt_id'], prompt.id);

      // A second desktop that comes now gets the same request again, a client
      // without requests gets a question it can answer with a call.
      final late = await lab.connect(takesRequests: true);
      final snapshot = await late.call('session.resume', {'session_id': id});
      expect(snapshot.objects('open_requests').single['id'], request['id']);
      expect(snapshot['prompts'], isEmpty);
      final simple = await lab.connect();
      final row = (await simple.call('session.resume', {
        'session_id': id,
      })).objects('prompts').single;
      expect(row['question'], 'Which one?');
      // Every question has a name of its own there.
      expect(row['prompt_id'], '${prompt.id}-$first');

      // The simple one answers the first question, the desktop the rest. Until
      // then the other desktop can change what was answered.
      await simple.call('clarify.respond', {
        'session_id': id,
        'execution_generation': 1,
        'prompt_id': row['prompt_id'],
        'answer': 'the left one',
      });
      await simple.event('clarify.settled');
      final next = await simple.event('clarify.request');
      expect(next.payload['question'], 'Why?');
      expect(
        await late.call('clarify.lock', {
          'request_id': request['id'],
          'question_id': first,
          'answer': 'no, the right one',
        }),
        {
          'status': 'ok',
          'remaining': [second],
        },
      );
      desktop.send(reply(request, {second: 'because'}));
      final result =
          '${(await desktop.event('tool.complete')).payload['result']}';
      expect(result, contains('no, the right one'));
      expect(result, isNot(contains('the left one')));
      expect(result, contains('because'));
      for (final one in [desktop, late]) {
        final gone = await one.event('request.cancel');
        expect(gone.payload['id'], request['id']);
      }
      expect(
        simple.events.where((event) => event.type == 'clarify.settled'),
        hasLength(2),
      );
      await desktop.endOf(receipt);
    });

    test('an answer can be changed until the last one is given', () async {
      final (desktop, receipt, request) = await askTogether();
      final [first, second] = idsOf(request);
      Future<JsonMap> lock(String question, String? answer) =>
          desktop.call('clarify.lock', {
            'request_id': request['id'],
            'question_id': question,
            'answer': answer,
          });
      final open = {
        'status': 'ok',
        'remaining': [second],
      };
      expect(await lock(first, 'the left one'), open);
      expect(await lock(first, null), open);
      expect(await lock(first, 'the right one'), open);
      expect(await lock(second, 'because'), {
        'status': 'ok',
        'remaining': isEmpty,
      });
      final result =
          '${(await desktop.event('tool.complete')).payload['result']}';
      expect(result, contains('the right one'));
      expect(result, isNot(contains('the left one')));
      expect(await lock(first, 'the left one'), {'status': 'expired'});
      await desktop.endOf(receipt);
    });

    test('what was locked counts when the time is over', () async {
      final (desktop, receipt, request) = await askTogether();
      final [first, _] = idsOf(request);
      Future<JsonMap> isBusy(String request) => desktop.call(
        'clarify.activity',
        {'session_id': id, 'request_id': request},
      );
      final requestId = request.str('id')!;
      // Somebody who fills in the card gets more time, and so does an answer.
      clock.offset = const Duration(minutes: 4);
      expect(await isBusy(requestId), {'status': 'ok'});
      clock.offset = const Duration(minutes: 8);
      expect(
        await desktop.call('clarify.lock', {
          'request_id': requestId,
          'question_id': first,
          'answer': 'the left one',
        }),
        containsPair('status', 'ok'),
      );
      final prompt = lab.phone.runtime.interactions.open(sessionId: id).single;
      expect(
        prompt.deadline!.difference(prompt.createdAt).inSeconds,
        closeTo(13 * 60, 20),
      );
      expect(await isBusy('srq-000000000000'), {'status': 'expired'});
      clock.offset = const Duration(minutes: 14);
      expect(await isBusy(requestId), {'status': 'expired'});
      final gone = await desktop.event('request.cancel');
      expect(gone.payload['reason'], 'timeout');
      final result =
          '${(await desktop.event('tool.complete')).payload['result']}';
      expect(result, contains('the left one'));
      expect(result, contains('unanswered'));
      await desktop.endOf(receipt);
    });

    test('a question with a call gets more time as well', () async {
      final (receipt, asked) = await askQuestion();
      Future<JsonMap> isBusy() => client.call('clarify.activity', {
        'session_id': id,
        'request_id': asked.payload['prompt_id'],
      });
      clock.offset = const Duration(minutes: 4);
      expect(await isBusy(), {'status': 'ok'});
      clock.offset = const Duration(minutes: 8);
      expect(
        await client.call('clarify.respond', answer(asked, {'answer': 'red'})),
        containsPair('status', 'resolved'),
      );
      expect(await isBusy(), {'status': 'expired'});
      await client.endOf(receipt);
    });

    test('a client that cannot show them leaves them to the others', () async {
      final (desktop, receipt, request) = await askTogether();
      final other = await lab.connect(takesRequests: true);
      await other.call('session.resume', {'session_id': id});
      desktop.send({
        'jsonrpc': '2.0',
        'id': request['id'],
        'error': {'code': -32601, 'message': 'not shown'},
      });
      await desktop.call('ping');
      expect(lab.phone.runtime.interactions.open(sessionId: id), hasLength(1));
      other.send(reply(request, {for (final id in idsOf(request)) id: 'x'}));
      expect((await other.endOf(receipt)).payload['outcome'], 'completed');
    });

    test('when nobody can show them, the turn goes on', () async {
      final (desktop, receipt, request) = await askTogether();
      desktop.send({
        'jsonrpc': '2.0',
        'id': request['id'],
        'error': {'code': -32601, 'message': 'not shown'},
      });
      expect((await desktop.endOf(receipt)).payload['outcome'], 'completed');
    });

    test('outlive the connection that was asked', () async {
      final (desktop, receipt, request) = await askTogether();
      await desktop.hangUp();
      final back = await lab.connect(takesRequests: true);
      final hello = await back.call('client.hello', {
        'capabilities': {'server_requests': true},
        'watermarks': {id: 0},
      });
      expect(hello.objects('open_requests').single['id'], request['id']);
      await back.call('session.resume', {'session_id': id});
      back.send(reply(request, {for (final id in idsOf(request)) id: 'x'}));
      expect((await back.endOf(receipt)).payload['outcome'], 'completed');
    });

    test('a run that nobody watches is told so', () async {
      lab.model
        ..calls('clarify', {
          'questions': [
            {'question': 'Which one?'},
          ],
        })
        ..says('I took the first.');
      final receipt = await client.submit(id, 'Go', more: {'finite': true});
      final end = await client.endOf(receipt);
      expect(end.payload['text'], 'I took the first.');
      expect(client.types, isNot(contains('clarify.request')));
    });

    test('a lock of a request that is gone', () async {
      expect(
        await client.call('clarify.lock', {
          'request_id': 'srq-000000000000',
          'question_id': 'q1',
          'answer': 'x',
        }),
        {'status': 'expired'},
      );
    });
  });

  test('the phone answers, and the clients see it', () async {
    final (receipt, asked) = await askApproval();
    await lab.phone.runtime.interactions.approve(
      asked.payload.str('prompt_id')!,
      ApprovalChoice.once,
      by: Principal.owner,
    );
    await client.event('approval.settled');
    expect((await client.endOf(receipt)).payload['outcome'], 'completed');
  });
}
