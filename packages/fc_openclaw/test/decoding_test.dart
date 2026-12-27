import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:test/test.dart';

import 'support/fixtures.dart';

/// Decodes answers recorded from a real gateway of version 2026.12.21.
void main() {
  final answers = fixture('answers.json');

  test('hello', () {
    final hello = GatewayHello.fromJson(
      fixture('hello.json').requireObject('payload'),
    );
    expect(hello.protocol, 4);
    expect(hello.server.version, isNotEmpty);
    expect(hello.offers('chat.send'), isTrue);
    expect(hello.offers('sessions.unsubscribe'), isFalse);
    expect(hello.events, containsAll(['chat', 'agent', 'sessions.changed']));
    expect(hello.capabilities, contains('node-permission-errors'));
    expect(hello.auth.role, 'operator');
    expect(hello.policy.tickInterval, const Duration(seconds: 30));
    expect(hello.policy.maxPayload, 26214400);
    expect(hello.sessionDefaults.mainSessionKey, 'agent:main:main');
    expect(hello.presence, isNotEmpty);
  });

  test('sessions', () {
    final page = SessionPage.fromJson(
      fixture('sessions_list.json').requireObject('payload'),
    );
    expect(page.sessions, isNotEmpty);
    expect(page.sessions.map((s) => s.key), contains('agent:main:main'));
    for (final session in page.sessions) {
      expect(session.displayName, isNotEmpty);
    }
  });

  test('agents and models', () {
    final agents = AgentList.fromJson(answers.requireObject('agents.list'));
    expect(agents.defaultId, 'main');
    expect(agents.agents.single.id, 'main');

    final models = answers
        .requireObject('models.list')
        .objects('models')
        .map(ModelInfo.fromJson);
    expect(models, isNotEmpty);
    final reasoning = models.firstWhere((m) => m.id == 'mock-reasoning');
    expect(reasoning.provider, 'mock');
    expect(reasoning.canReason, isTrue);
  });

  test('skills', () {
    final skills = answers
        .requireObject('skills.status')
        .objects('skills')
        .map(SkillInfo.fromJson);
    expect(skills, hasLength(3));
    for (final skill in skills) {
      expect(skill.key, isNotEmpty);
      expect(skill.description, isNotEmpty);
    }
  });

  test('scheduled jobs and their runs', () {
    final job = CronJob.fromJson(
      answers.requireObject('cron.list').objects('jobs').single,
    );
    expect(job.name, 'Lab job');
    expect(
      job.schedule,
      isA<CronEvery>().having((s) => s.interval.inHours, 'interval', 1),
    );
    expect(
      job.payload,
      isA<CronAgentTurn>().having((p) => p.message, 'text', 'cron says hi'),
    );
    expect(job.nextRunAt, isNotNull);
    expect(job.delivery?.mode, 'announce');

    // The agent answered, but nobody could be told: that counts as failed.
    final run = CronRun.fromJson(
      answers.requireObject('cron.runs').objects('entries').first,
    );
    expect(run.status, 'ok');
    expect(run.completionStatus, 'failed');
    expect(run.runId, startsWith('cron-request.'));
  });

  test('a job that is due says what holds it back', () {
    CronJob job(Object? deferred) => CronJob.fromJson({
      'id': 'j1',
      'state': {'nextRunAtMs': 1000, 'admissionDeferred': ?deferred},
    });

    expect(job(null).deferredReason, isNull);
    expect(
      job({
        'reason': 'active-hours',
        'sinceMs': 1000,
        'attempts': 1,
        'retryAtMs': 2000,
      }).deferredReason,
      'active-hours',
    );
  });

  test('paired devices and nodes', () {
    final devices = DeviceList.fromJson(
      answers.requireObject('device.pair.list'),
    );
    expect(devices.paired, isNotEmpty);
    expect(devices.paired.expand((d) => d.roles), contains('node'));

    final node = NodeInfo.fromJson(
      answers.requireObject('node.list').objects('nodes').first,
    );
    expect(node.displayName, 'Lab iPhone');
    expect(node.commands, contains('location.get'));
    expect(node.permissions['camera'], isTrue);
  });

  test('health', () {
    expect(GatewayHealth.fromJson(answers.requireObject('health')).ok, isTrue);
  });

  test('a tool call that the gateway hides is skipped', () {
    AgentEvent? call({bool? display}) => AgentEvent.tryParse({
      'runId': 'r',
      'stream': 'tool',
      'data': {'phase': 'start', 'toolCallId': 't', 'display': ?display},
    });
    expect(call(), isA<AgentTool>());
    expect(call(display: false), isNull);
  });

  group('tolerates surprises', () {
    test('members of the wrong type and unknown members', () {
      final session = SessionInfo.fromJson({
        'key': 'k',
        'updatedAt': 'yesterday',
        'label': 7,
        'future': {'a': 1},
      });
      expect(session.key, 'k');
      expect(session.updatedAt, isNull);
    });

    test('an unknown kind of schedule keeps its data', () {
      final schedule = CronSchedule.fromJson({'kind': 'moon', 'phase': 'full'});
      expect(schedule.toJson(), {'kind': 'moon', 'phase': 'full'});
    });

    test('an unknown event of a run is skipped', () {
      expect(ChatEvent.tryParse({'runId': 'r', 'state': 'dreaming'}), isNull);
      expect(AgentEvent.tryParse({'runId': 'r', 'stream': 'x'}), isNull);
      expect(ChatEvent.tryParse({'state': 'delta'}), isNull);
    });

    test('an approval without id is skipped', () {
      expect(ApprovalRequest.tryParse(const {}, ApprovalKind.exec), isNull);
    });
  });
}
