import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../openclaw_lab.dart';

void main() {
  late Lab lab;
  late ScriptedModel model;
  late Wire wire;
  late FakeTool tool;

  setUp(() async {
    lab = await Lab.open();
    model = lab.phone.model;
    wire = await lab.operator();
    tool = FakeTool('send_it', risk: ToolRisk.outbound);
    lab.phone.runtime.tools.register(tool);
  });

  Future<void> send(String text, {String id = 'r1'}) => wire.call('chat.send', {
    'sessionKey': 'main',
    'message': text,
    'idempotencyKey': id,
  });

  Future<JsonMap> end([String id = 'r1']) =>
      wire.event('chat', (p) => p['runId'] == id && p['state'] == 'final');

  void askTwice() => model
    ..calls('send_it', {'to': 'Ann'})
    ..says('Sent.');

  group('approvals', () {
    test('are asked, shown in the run, and answered', () async {
      askTwice();
      await send('send it');
      final asked = await wire.event('exec.approval.requested');
      final id = asked['id'];
      final request = asked['request']! as JsonMap;
      expect(asked['approvalKind'], 'exec');
      expect(request['command'], contains('Ann'));
      expect(request['sessionKey'], 'agent:default:main');
      expect(request['runId'], 'r1');
      expect(request['allowedDecisions'], containsAll(['allow-once', 'deny']));
      final waiting = await wire.event(
        'agent',
        (p) => (p['data']! as JsonMap)['phase'] == 'waiting-approval',
      );
      expect((waiting['data']! as JsonMap)['approvalId'], id);

      final list = await wire.ask('exec.approval.list');
      expect((list['payload']! as List).cast<JsonMap>().single, asked);
      final details = await wire.call('exec.approval.get', {'id': id});
      expect(details['commandText'], request['command']);
      final open = await wire.call('approval.get', {'id': id});
      expect(open['approval'], containsPair('status', 'pending'));
      final history = await wire.call('chat.history', {'sessionKey': 'main'});
      expect(((history['inFlightRun']! as JsonMap)['events']! as List).last, {
        'stream': 'lifecycle',
        'data': waiting['data'],
      });

      expect(tool.calls, isEmpty);
      expect(
        await wire.call('exec.approval.resolve', {
          'id': id,
          'decision': 'allow-once',
        }),
        {'ok': true},
      );
      final resolved = await wire.event('exec.approval.resolved');
      expect(resolved['id'], id);
      expect(resolved['decision'], 'allow-once');
      await end();
      expect(tool.calls, hasLength(1));

      // The second to answer hears that it was settled, and how.
      expect(
        await wire.call('exec.approval.resolve', {
          'id': id,
          'decision': 'allow-once',
        }),
        {'ok': true},
      );
      final late = await wire.refusal('exec.approval.resolve', {
        'id': id,
        'decision': 'deny',
      });
      expect(late['details'], {'reason': 'APPROVAL_ALREADY_RESOLVED'});
      final after = await wire.call('approval.resolve', {
        'id': id,
        'kind': 'exec',
        'decision': 'deny',
      });
      expect(after['applied'], isFalse);
      expect(after['approval'], containsPair('status', 'allowed'));
    });

    test('can be denied in the newer form', () async {
      askTwice();
      await send('send it');
      final asked = await wire.event('exec.approval.requested');
      final reply = await wire.call('approval.resolve', {
        'id': asked['id'],
        'kind': 'exec',
        'decision': 'deny',
      });
      expect(reply['applied'], isTrue);
      final approval = reply['approval']! as JsonMap;
      expect(approval, containsPair('status', 'denied'));
      expect(approval, containsPair('decision', 'deny'));
      expect(approval['resolvedAtMs'], isA<int>());
      await end();
      expect(tool.calls, isEmpty);
    });

    test('are refused in the words of the reference', () async {
      final unknown = await wire.refusal('exec.approval.resolve', {
        'id': 'bogus',
        'decision': 'deny',
      });
      expect(unknown['message'], 'unknown or expired approval id');
      expect(unknown['details'], containsPair('reason', 'APPROVAL_NOT_FOUND'));
      final odd = await wire.refusal('exec.approval.resolve', {
        'id': 'bogus',
        'decision': 'maybe',
      });
      expect(odd['message'], 'invalid decision');
      expect((await wire.ask('plugin.approval.list'))['payload'], isEmpty);
    });

    test('go only to those who may and want to answer', () async {
      final plain = await lab.operator(seed: 2, caps: const ['tool-events']);
      final reader = await lab.operator(
        seed: 3,
        scopes: const ['operator.read'],
      );
      askTwice();
      await send('send it');
      final asked = await wire.event('exec.approval.requested');
      await plain.event(
        'agent',
        (p) => (p['data']! as JsonMap)['phase'] == 'waiting-approval',
      );
      expect(plain.eventsOf('exec.approval.requested'), isEmpty);
      final error = await reader.refusal('exec.approval.resolve', {
        'id': asked['id'],
        'decision': 'allow-once',
      });
      expect(error['message'], 'missing scope: operator.approvals');
      expect(reader.eventsOf('exec.approval.requested'), isEmpty);
    });

    test('reach a client that knows only those of plugins', () async {
      final terminal = await lab.operator(
        seed: 2,
        caps: const ['tool-events', 'plugin-approvals'],
      );
      askTwice();
      await send('send it');
      final asked = await terminal.event('plugin.approval.requested');
      final request = asked['request']! as JsonMap;
      expect(request['title'], isA<String>());
      expect((request['title']! as String).length, lessThanOrEqualTo(80));
      expect(request['detail'], contains('Ann'));
      expect(request['sessionKey'], 'agent:default:main');
      expect(request['allowedDecisions'], containsAll(['allow-once', 'deny']));
      final list = await terminal.ask('plugin.approval.list');
      expect((list['payload']! as List).cast<JsonMap>().single, asked);
      // Nobody sees one twice.
      expect(terminal.eventsOf('exec.approval.requested'), isEmpty);
      expect(wire.eventsOf('plugin.approval.requested'), isEmpty);
      expect((await wire.ask('plugin.approval.list'))['payload'], isEmpty);

      expect(
        await terminal.call('plugin.approval.resolve', {
          'id': asked['id'],
          'decision': 'allow-once',
        }),
        {'ok': true},
      );
      final resolved = await terminal.event('plugin.approval.resolved');
      expect(resolved, containsPair('id', asked['id']));
      expect(resolved, containsPair('decision', 'allow-once'));
      await end();
      expect(tool.calls, hasLength(1));
    });

    test('are told to those who show them in the chat', () async {
      final page = await lab.operator(seed: 2);
      await page.call('sessions.messages.subscribe', {
        'key': 'main',
        'includeApprovals': true,
      });
      askTwice();
      await send('send it');
      final open = await page.event('session.approval');
      expect(open['phase'], 'pending');
      expect(open['sessionKey'], 'agent:default:main');
      final approval = open['approval']! as JsonMap;
      expect(approval['status'], 'pending');
      expect(wire.eventsOf('session.approval'), isEmpty);
      await wire.call('exec.approval.resolve', {
        'id': approval['id'],
        'decision': 'deny',
      });
      final over = await page.event(
        'session.approval',
        (p) => p['phase'] == 'terminal',
      );
      expect(over['approval'], containsPair('status', 'denied'));
      expect(over['approval'], containsPair('id', approval['id']));
    });

    test('are not decided with a key that may not', () async {
      final weak = await lab.operator(
        seed: 2,
        auth: {'token': lab.newKey(canApprove: false, canAdminister: false)},
        scopes: const ['operator.read', 'operator.write', 'operator.approvals'],
      );
      askTwice();
      await send('send it');
      final asked = await wire.event('exec.approval.requested');
      final reply = await weak.ask('exec.approval.resolve', {
        'id': asked['id'],
        'decision': 'allow-once',
      });
      expect(reply['ok'], isFalse);
      expect(tool.calls, isEmpty);
    });
  });

  group('questions', () {
    Future<JsonMap> ask() async {
      model
        ..calls('clarify', {
          'questions': [
            {
              'question': 'Which color?',
              'choices': ['Red', 'Blue'],
            },
          ],
        })
        ..says('Fine.');
      await send('paint it');
      return wire.event('question.requested');
    }

    test('are asked and answered', () async {
      final record = await ask();
      final id = record['id'];
      expect(record['status'], 'pending');
      expect(record['sessionKey'], 'agent:default:main');
      expect(record['questions'], [
        {
          'questionId': 'q1',
          'header': 'Answer',
          'question': 'Which color?',
          'options': [
            {'label': 'Red'},
            {'label': 'Blue'},
          ],
          'isOther': true,
        },
      ]);
      expect(await wire.call('question.list'), {
        'questions': [record],
      });
      expect(await wire.call('question.get', {'id': id}), {'question': record});
      final wrong = await wire.refusal('question.resolve', {
        'id': id,
        'answers': {
          'answers': {
            'other': ['Red'],
          },
        },
      });
      expect(wrong['details'], {'reason': 'QUESTION_INVALID_ANSWER'});
      final answers = {
        'answers': {
          'q1': ['Blue'],
        },
      };
      expect(
        await wire.call('question.resolve', {'id': id, 'answers': answers}),
        {'status': 'answered', 'answers': answers},
      );
      final event = await wire.event('question.resolved');
      expect(event, containsPair('status', 'answered'));
      expect(event, containsPair('answers', answers));
      await end();
      final history = await wire.call('chat.history', {'sessionKey': 'main'});
      final told = (history['messages']! as List).cast<JsonMap>().firstWhere(
        (m) => m['role'] == 'toolResult',
      );
      expect('${told['content']}', contains('Blue'));
      final late = await wire.refusal('question.resolve', {
        'id': id,
        'cancel': true,
      });
      expect(late['message'], "question '$id' is already answered");
      final after = await wire.call('question.get', {'id': id});
      expect(after['question'], containsPair('status', 'answered'));
    });

    test('can be put aside', () async {
      final record = await ask();
      expect(
        await wire.call('question.resolve', {
          'id': record['id'],
          'cancel': true,
        }),
        {'status': 'cancelled'},
      );
      final event = await wire.event('question.resolved');
      expect(event['status'], 'cancelled');
      expect(event, isNot(contains('answers')));
      await end();
      final error = await wire.refusal('question.get', {'id': 'none'});
      expect(error['message'], "question 'none' was not found");
      expect(error['details'], {'reason': 'QUESTION_NOT_FOUND'});
    });
  });
}
