import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:test/test.dart';

import 'support/fake_gateway.dart';
import 'support/fake_time.dart';
import 'support/fixtures.dart';
import 'support/setup.dart';

void main() {
  late Bench bench;
  late FakeGateway gateway;
  late OpenClawConnection connection;

  setUp(() async {
    bench = await Bench.create();
    gateway = bench.gateway;
    connection = bench.connection();
    addTearDown(connection.close);
  });

  Future<OpenClawOperator> open() async {
    final operator_ = OpenClawOperator(connection, timers: bench.time.timer);
    addTearDown(operator_.close);
    connection.start();
    await settle();
    return operator_;
  }

  JsonMap approval(String id, {int seconds = 60}) {
    final now = gateway.nowMs;
    return {
      'id': id,
      'createdAtMs': now,
      'expiresAtMs': now + seconds * 1000,
      'request': {
        'command': 'ls',
        'allowedDecisions': ['allow-once', 'deny'],
      },
    };
  }

  List<String> ids(OpenClawOperator operator_) => [
    for (final a in operator_.approvals.pending) a.id,
  ];

  group('approvals', () {
    setUp(() {
      gateway.methods.addAll({
        'exec.approval.list': (_, _) => <Object?>[],
        'plugin.approval.list': (_, _) => <Object?>[],
        'exec.approval.resolve': (_, _) => {'ok': true},
        'plugin.approval.resolve': (_, _) => {'ok': true},
      });
    });

    test('of a real gateway are understood', () async {
      final event = recording('run_tool_approval.jsonl')
          .firstWhere((f) => f['event'] == 'exec.approval.requested');
      final request = ApprovalRequest.tryParse(
        event.requireObject('payload'),
        ApprovalKind.exec,
      )!;
      expect(request.command, 'touch /work && echo approved-ran');
      expect(request.decisions, {
        ApprovalDecision.allowOnce,
        ApprovalDecision.deny,
      });
      expect(request.sessionKey, 'agent:main:main');
      expect(request.expiresAt, isNotNull);
    });

    test('that wait already are loaded, new ones follow', () async {
      gateway.methods['exec.approval.list'] = (_, _) => [approval('a')];
      final operator_ = await open();
      expect(ids(operator_), ['a']);
      gateway.peer.broadcast('plugin.approval.requested', {
        ...approval('b'),
        'request': {'title': 'Send mail', 'description': 'To Ann'},
      });
      await settle();
      expect(ids(operator_), ['a', 'b']);
      expect(operator_.approvals.pending.last.kind, ApprovalKind.plugin);
    });

    test('of the gateway itself are shown and answered too', () async {
      JsonMap change(String id) => {
        ...approval(id),
        'request': {
          'title': 'OpenClaw change',
          'description': 'set config ui.seamColor',
          'command': 'set config ui.seamColor',
          'allowedDecisions': ['allow-once', 'deny'],
        },
      };
      gateway.methods.addAll({
        'openclaw.approval.list': (_, _) => [change('a')],
        'approval.resolve': (_, _) => {'applied': true},
      });
      final operator_ = await open();
      gateway.peer.broadcast('openclaw.approval.requested', change('b'));
      await settle();
      final [a, b] = operator_.approvals.pending;
      expect(b.title, 'OpenClaw change');
      expect(b.description, 'set config ui.seamColor');
      expect(b.command, isNull);
      await operator_.approvals.resolve(a, ApprovalDecision.allowOnce);
      expect(gateway.peer.paramsOf('approval.resolve').single, {
        'id': 'a',
        'kind': 'system-agent',
        'decision': 'allow-once',
      });
      expect(ids(operator_), ['b']);
      // Somebody else was faster.
      gateway.methods['approval.resolve'] = (_, _) => {'applied': false};
      await expectLater(
        operator_.approvals.resolve(b, ApprovalDecision.deny),
        throwsA(isA<GatewayRejected>()),
      );
      expect(ids(operator_), isEmpty);
    });

    test('answered while the list loads do not come back', () async {
      late String requestId;
      gateway.methods['exec.approval.list'] = (_, peer) {
        requestId = peer.requests.last.id;
        return noAnswer;
      };
      final operator_ = await open();
      gateway.peer
        ..broadcast('exec.approval.resolved', {'id': 'a'})
        ..broadcast('exec.approval.requested', approval('c'))
        ..respond(requestId, [approval('a'), approval('b')]);
      await settle();
      expect(ids(operator_), unorderedEquals(['b', 'c']));
    });

    test('leave when answered, here or elsewhere', () async {
      gateway.methods['exec.approval.list'] = (_, _) => [
        approval('a'),
        approval('b'),
      ];
      final operator_ = await open();
      final [a, _] = operator_.approvals.pending;
      await operator_.approvals.resolve(a, ApprovalDecision.allowOnce);
      expect(ids(operator_), ['b']);
      expect(gateway.peer.paramsOf('exec.approval.resolve').single, {
        'id': 'a',
        'decision': 'allow-once',
      });
      gateway.peer.broadcast('exec.approval.resolved', {'id': 'b'});
      await settle();
      expect(ids(operator_), isEmpty);
    });

    test('answered too late leave with an error', () async {
      gateway.methods['exec.approval.list'] = (_, _) => [approval('a')];
      gateway.methods['exec.approval.resolve'] = (_, _) => throw const Refusal(
        'INVALID_REQUEST',
        'unknown or expired approval id',
      );
      final operator_ = await open();
      await expectLater(
        operator_.approvals.resolve(
          operator_.approvals.pending.single,
          ApprovalDecision.deny,
        ),
        throwsA(isA<GatewayRejected>()),
      );
      expect(ids(operator_), isEmpty);
    });

    test('are sorted by age, however they arrived', () async {
      final operator_ = await open();
      final old = approval('old');
      await bench.time.advance(const Duration(seconds: 1));
      gateway.peer.broadcast('exec.approval.requested', approval('new'));
      await settle();
      gateway.methods['exec.approval.list'] = (_, _) => [old];
      gateway.peer.broadcast('exec.approval.requested', old);
      await settle();
      expect(ids(operator_), ['old', 'new']);
    });

    test('stay as long as the gateway means, whatever the clock of the phone '
        'says', () async {
      for (final lead in const [Duration(hours: -1), Duration(hours: 1)]) {
        gateway.clockLead = lead;
        gateway.methods['exec.approval.list'] = (_, _) => [approval('a')];
        final operator_ = await open();
        expect(ids(operator_), ['a']);
        await bench.time.advance(const Duration(seconds: 59));
        expect(ids(operator_), ['a']);
        gateway.methods['exec.approval.list'] = (_, _) => <Object?>[];
        await bench.time.advance(const Duration(seconds: 1));
        expect(ids(operator_), isEmpty);
        await operator_.close();
        await connection.close();
        connection = bench.connection();
        addTearDown(connection.close);
      }
    });

    test('refuse a decision that is not offered', () async {
      gateway.methods['exec.approval.list'] = (_, _) => [approval('a')];
      final operator_ = await open();
      await expectLater(
        operator_.approvals.resolve(
          operator_.approvals.pending.single,
          ApprovalDecision.allowAlways,
        ),
        throwsArgumentError,
      );
      expect(gateway.peer.paramsOf('exec.approval.resolve'), isEmpty);
    });

    test('expire by themselves, with one timer at a time', () async {
      final before = bench.time.armed;
      gateway.methods['exec.approval.list'] = (_, _) => [
        approval('a', seconds: 5),
        approval('b', seconds: 9),
      ];
      final operator_ = await open();
      // One for the tick watchdog, one for the inbox.
      expect(bench.time.armed - before, lessThanOrEqualTo(3));
      await bench.time.advance(const Duration(seconds: 6));
      expect(ids(operator_), ['b']);
      await bench.time.advance(const Duration(seconds: 6));
      expect(ids(operator_), isEmpty);
    });

    test('are shown even if those of another kind cannot be loaded', () async {
      gateway.methods['exec.approval.list'] = (_, _) => [approval('a')];
      final operator_ = await open();
      gateway.methods['plugin.approval.list'] = (_, _) => [approval('b')];
      await gateway.peer.close(1006);
      await bench.time.advance(const Duration(seconds: 1));
      expect(ids(operator_), ['a', 'b']);
      gateway.methods['exec.approval.list'] = (_, _) => [approval('c')];
      gateway.methods['plugin.approval.list'] = (_, _) =>
          throw const Refusal('UNAVAILABLE', 'the store is broken');
      await gateway.peer.close(1006);
      await bench.time.advance(const Duration(seconds: 1));
      // What was known of the broken kind stays until it expires.
      expect(ids(operator_), ['b', 'c']);
    });

    test('are asked for again when the gateway was busy', () async {
      var isBusy = true;
      gateway.methods['exec.approval.list'] = (_, _) => isBusy
          ? throw const Refusal('UNAVAILABLE', 'busy', retryable: true)
          : [approval('a')];
      final operator_ = await open();
      expect(ids(operator_), isEmpty);
      isBusy = false;
      await bench.time.advance(const Duration(seconds: 2));
      expect(ids(operator_), ['a']);
    });

    test('are loaded again after an interruption', () async {
      gateway.methods['exec.approval.list'] = (_, _) => [approval('a')];
      final operator_ = await open();
      gateway.methods['exec.approval.list'] = (_, _) => [approval('z')];
      await gateway.peer.close(1006);
      await bench.time.advance(const Duration(seconds: 1));
      expect(ids(operator_), ['z']);
    });
  });

  test('questions are answered by value or dismissed', () async {
    final now = gateway.nowMs;
    JsonMap question(String id) => {
      'id': id,
      'status': 'pending',
      'createdAtMs': now,
      'expiresAtMs': now + 60000,
      'questions': [
        {
          'questionId': 'color',
          'header': 'Color',
          'question': 'Which color?',
          'options': [
            {'label': 'Red'},
            {'label': 'Blue', 'value': 'b'},
          ],
        },
      ],
    };
    gateway.methods.addAll({
      'question.list': (_, _) => {
        'questions': [question('q1')],
      },
      'question.resolve': (_, _) => {'ok': true},
    });
    final operator_ = await open();
    gateway.peer.broadcast('question.requested', question('q2'));
    await settle();
    final [first, second] = operator_.questions.pending;
    expect(first.questions.single.options.map((o) => o.value), ['Red', 'b']);
    await operator_.questions.answer(first, {
      'color': ['b'],
    });
    await operator_.questions.dismiss(second);
    expect(operator_.questions.pending, isEmpty);
    expect(gateway.peer.paramsOf('question.resolve'), [
      {
        'id': 'q1',
        'answers': {
          'answers': {
            'color': ['b'],
          },
        },
      },
      {'id': 'q2', 'cancel': true},
    ]);
  });

  group('sessions', () {
    test('requests fit the schemas', () async {
      gateway.methods.addAll({
        'sessions.list': (_, _) =>
            fixture('sessions_list.json').requireObject('payload'),
        'sessions.create': (_, _) => {'ok': true, 'key': 'agent:main:x'},
        'sessions.patch': (_, _) => {
          'ok': true,
          'resolved': {'model': 'm', 'modelProvider': 'p'},
        },
        'sessions.reset': (_, _) => {'ok': true},
        'sessions.delete': (_, _) => {'ok': true, 'deleted': true},
        'sessions.describe': (_, _) => {'session': null},
      });
      final sessions = (await open()).sessions;
      expect((await sessions.list(search: 'x')).sessions, isNotEmpty);
      expect(await sessions.create(label: 'New'), 'agent:main:x');
      final resolved = await sessions.patch(
        'agent:main:x',
        const SessionPatch(
          label: SetTo('Name'),
          model: SetTo('p/m'),
          thinkingLevel: SetTo(null),
          isPinned: true,
        ),
      );
      expect(resolved.model, 'm');
      // Null returns to the default; settings left alone are not sent.
      expect(gateway.peer.paramsOf('sessions.patch').single, {
        'key': 'agent:main:x',
        'label': 'Name',
        'model': 'p/m',
        'thinkingLevel': null,
        'pinned': true,
      });
      await sessions.reset('agent:main:x');
      expect(await sessions.delete('agent:main:x'), isTrue);
      expect(await sessions.describe('agent:main:x'), isNull);
    });

    test('can be changed while a run changes them too', () async {
      var calls = 0;
      gateway.methods['sessions.patch'] = (_, _) => ++calls < 3
          ? throw const Refusal(
              'UNAVAILABLE',
              'Session patch failed unexpectedly. Retry the request.',
              retryable: true,
            )
          : {
              'ok': true,
              'resolved': {'model': 'm'},
            };
      final sessions = (await open()).sessions;
      final patched = sessions.patch(
        'main',
        const SessionPatch(model: SetTo('p/m')),
      );
      await bench.time.advance(const Duration(seconds: 2));
      expect((await patched).model, 'm');
    });

    test('can be deleted right after a run', () async {
      var calls = 0;
      gateway.methods['sessions.delete'] = (_, _) => ++calls < 2
          ? throw const Refusal(
              'INVALID_REQUEST',
              'Session main changed before deletion. Retry.',
              details: {'reason': 'session-changed'},
            )
          : {'ok': true, 'deleted': true};
      final sessions = (await open()).sessions;
      final deleted = sessions.delete('main');
      await bench.time.advance(const Duration(seconds: 2));
      expect(await deleted, isTrue);
    });

    test('are watched across interruptions', () async {
      gateway.methods['sessions.subscribe'] = (_, _) => {'subscribed': true};
      final sessions = (await open()).sessions;
      final seen = <String?>[];
      final watching = sessions.watch().listen((c) => seen.add(c?.key));
      await settle();
      gateway.peer.broadcast('sessions.changed', {
        'sessionKey': 'agent:main:main',
        'reason': 'patch',
      });
      await settle();
      expect(seen, [null, 'agent:main:main']);
      await gateway.peer.close(1006);
      await bench.time.advance(const Duration(seconds: 1));
      expect(seen, [null, 'agent:main:main', null]);
      await watching.cancel();
    });
  });

  group('scheduled jobs', () {
    test('are read page by page', () async {
      gateway.methods['cron.list'] = (p, _) => p['offset'] == 0
          ? {
              'jobs': [
                {'id': 'a', 'name': 'A'},
              ],
              'hasMore': true,
              'nextOffset': 1,
            }
          : {
              'jobs': [
                {'id': 'b', 'name': 'B'},
              ],
              'hasMore': false,
              'nextOffset': null,
            };
      final jobs = await (await open()).cron.list();
      expect(jobs.map((j) => j.id), ['a', 'b']);
    });

    test('requests fit the schemas', () async {
      gateway.methods.addAll({
        'cron.add': (_, _) => fixture('answers.json').requireObject('cron.add'),
        'cron.update': (_, _) => {'id': 'a'},
        'cron.remove': (_, _) => {'removed': true},
        'cron.run': (_, _) => fixture('answers.json').requireObject('cron.run'),
        'cron.runs': (_, _) =>
            fixture('answers.json').requireObject('cron.runs'),
      });
      final cron = (await open()).cron;
      final drafts = [
        const CronDraft(
          name: 'daily',
          schedule: CronExpression('0 9 * * *', timeZone: 'Europe/Madrid'),
          payload: CronAgentTurn('news', model: 'p/m', thinking: 'low'),
          description: 'text',
        ),
        const CronDraft(
          name: 'hourly',
          schedule: CronEvery(Duration(hours: 1)),
          payload: CronSystemEvent('wake'),
          sessionTarget: 'main',
          delivery: CronDelivery(mode: 'none'),
        ),
        CronDraft(
          name: 'once',
          schedule: CronAt(DateTime.utc(2030)),
          payload: const CronAgentTurn('hi'),
          deleteAfterRun: true,
        ),
      ];
      for (final draft in drafts) {
        await cron.add(draft);
        await cron.update('a', draft);
      }
      await cron.setEnabled('a', enabled: false);
      expect(await cron.run('a'), startsWith('cron-request.'));
      expect(await cron.runs('a'), isNotEmpty);
      expect(await cron.remove('a'), isTrue);
    });
  });

  test('requests about devices and skills fit the schemas', () async {
    for (final method in [
      'device.pair.approve',
      'device.pair.reject',
      'device.pair.remove',
      'node.pair.approve',
      'node.pair.reject',
      'skills.update',
    ]) {
      gateway.methods[method] = (_, _) => <String, Object?>{};
    }
    gateway.methods['node.invoke'] = (_, _) => {
      'ok': true,
      'payload': {'lat': 1},
    };
    final operator_ = await open();
    final devices = operator_.devices;
    await devices.approveDevice('r');
    await devices.rejectDevice('r');
    await devices.removeDevice('d');
    await devices.approveNode('r');
    await devices.rejectNode('r');
    gateway.methods['device.pair.setupCode'] = (_, _) => {'setupCode': 'abc'};
    final code = await devices.createSetupCode(publicUrl: 'wss://a.example');
    expect(code.code, 'abc');
    gateway.methods['device.pair.setupCode'] = (_, _) => const {'ok': true};
    await expectLater(
      devices.createSetupCode(),
      throwsA(isA<UnexpectedAnswer>()),
    );
    expect(
      await devices.invoke(nodeId: 'n', command: 'location.get', params: {}),
      {'lat': 1},
    );
    await operator_.catalog.setSkillEnabled('s', enabled: true);
  });

  test('needs a connection in the operator role', () {
    final node = bench.connection(
      profile: const NodeProfile(caps: [], commands: []),
    );
    addTearDown(node.close);
    expect(() => OpenClawOperator(node), throwsArgumentError);
  });
}
