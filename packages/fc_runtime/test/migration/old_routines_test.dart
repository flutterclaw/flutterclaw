import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support.dart';

/// Routines as version 1 wrote them, and that they go on as they were.
void main() {
  late UpdatedPhone phone;
  late MigrationReport report;
  setUp(() => phone = UpdatedPhone());

  JsonMap job(String id, JsonMap values) => {
    'id': id,
    'name': id,
    'task': 'Do $id',
    'repeat': true,
    'enabled': true,
    'created_at': '2026-11-01T22:47:10.123456',
    'last_status': 'pending',
    ...values,
  };

  JsonMap rule(String id, JsonMap condition, {String task = 'Do it'}) => {
    'id': id,
    'name': 'Rule $id',
    'condition': {'operator': 'contains', ...condition},
    'task': task,
    'enabled': true,
  };

  const shop = {
    'id': 'w1',
    'name': 'Shop',
    'type': 'url',
    'target': 'https://shop.example/item/77',
    'interval_minutes': 60,
    'enabled': true,
  };

  Future<Map<String, CronJob>> update() async {
    report = (await phone.migrate())!;
    final runtime = await phone.open();
    return {for (final job in runtime.cron.jobs()) job.id: job};
  }

  Iterable<Object?> said(MigrationNoticeKind kind) =>
      noticesOf(report, kind).map((notice) => notice.values);

  group('a schedule that cron does not take runs as it did', () {
    for (final (written, now) in [
      ('*/60 * * * *', '0 * * * *'),
      ('*/90 * * * *', '0 * * * *'),
      ('0 */24 * * *', '0 0 * * *'),
      ('5/90 8 * * *', '5 8 * * *'),
      ('0 9 */40 * *', '0 9 1 * *'),
      ('0 9 * * 6-1', '0 9 * * 6,0,1'),
      ('*/15 0-6 * * 1-5', '*/15 0-6 * * 1-5'),
    ]) {
      test(written, () async {
        phone.legacy.writeJson('workspace/cron/jobs.json', [
          job('j1', {'cron_expression': written}),
        ]);
        final moved = (await update())['j1']!;
        expect(moved.state, CronJobState.active);
        expect((moved.schedule as RunOnCron).expression, now);
        expect(said(MigrationNoticeKind.routinePaused), isEmpty);
      });
    }
  });

  group('an interval goes on with the time it had planned', () {
    for (final (what, planned, next) in [
      ('tomorrow', '2027-01-05T08:03:00.000', DateTime(2027, 1, 5, 8, 3)),
      // Nothing makes up for what passed during the update.
      ('over', '2027-01-04T08:03:00.000', DateTime(2027, 1, 5, 8, 3)),
    ]) {
      test(what, () async {
        phone.legacy.writeJson('workspace/cron/jobs.json', [
          job('daily', {
            'interval_seconds': 86400,
            'last_run_at': '2027-01-04T08:03:00.000',
            'next_run_at': planned,
          }),
        ]);
        final moved = (await update())['daily']!;
        final now = updateTime.toLocal();
        expect(
          moved.nextRunAt!.toLocal(),
          next.difference(now) > const Duration(days: 1)
              ? DateTime(next.year, next.month, next.day - 1, 8, 3)
              : next,
        );
        final made = DateTime(2026, 11, 1, 22, 47, 10, 123, 456);
        expect(moved.createdAt.isAfter(made), isFalse);
        expect(made.difference(moved.createdAt).inHours, lessThan(24));
      });
    }

    for (final none in [null, -9223372036854775808]) {
      test('unless there was none ($none)', () async {
        phone.legacy.writeJson('workspace/cron/jobs.json', [
          job('daily', {'interval_seconds': 86400, 'next_run_at': ?none}),
        ]);
        final next = (await update())['daily']!.nextRunAt!.toLocal();
        expect((next.hour, next.minute), (22, 47));
      });
    }
  });

  test('results of a rule go where those of scheduled tasks go', () async {
    phone.legacy.config({
      'channels': {
        'telegram': {
          'enabled': true,
          'token': 'telegram-token-of-a-test',
          'allow_from': ['123456789'],
        },
      },
      'heartbeat': {'enabled': true, 'interval': 30},
    });
    final chat = phone.legacy.transcript('telegram:123456789')
      ..message('user', 'Hello');
    phone.legacy
      ..index([chat.entry('telegram:123456789')])
      ..writeJson('workspace/cron/jobs.json', [
        job('daily', {'cron_expression': '0 9 * * *'}),
      ])
      ..writeJson('workspace/watcher/watchers.json', [
        shop,
        {...shop, 'id': 'w2'},
      ])
      ..writeJson('workspace/automation/rules.json', [
        rule('r1', {'event_type': 'watcher', 'source_pattern': 'w1'}),
      ])
      ..write('workspace/HEARTBEAT.md', '- Look around\n');
    final jobs = await update();
    expect(
      {for (final job in jobs.values) job.id: job.deliver?.chatId},
      {
        'daily': '123456789',
        'r1': '123456789',
        // Neither of these told a chat anything.
        'w2': null,
        'default-heartbeat': null,
      },
    );
  });

  test('a rule goes on waiting for a scheduled task', () async {
    phone.legacy
      ..writeJson('workspace/cron/jobs.json', [
        job('0f3a-Brief', {'cron_expression': '0 7 * * *', 'task': 'My brief'}),
        job('other', {'cron_expression': '0 8 * * *'}),
      ])
      ..writeJson('workspace/automation/rules.json', [
        rule('after', {'event_type': 'cron', 'source_pattern': '0f3a-Brief'}),
        rule('log', {'event_type': 'cron'}, task: 'Log it'),
        rule('told', {
          'event_type': 'cron',
          'payload_field': 'task',
          'value': 'brief',
        }),
        rule('gone', {'event_type': 'cron', 'source_pattern': 'deleted'}),
        rule('any', {'event_type': '*'}),
      ]);
    final jobs = await update();
    expect(
      {
        for (final job in jobs.values)
          if (job.schedule case RunWhen(trigger: RoutineEnded(:final jobId)))
            job.id: (jobId, job.state),
      },
      {
        'after': ('0f3a-brief', CronJobState.active),
        'log': ('0f3a-brief', CronJobState.active),
        'log-2': ('other', CronJobState.active),
        'told': ('0f3a-brief', CronJobState.active),
      },
    );
    expect(jobs, contains('0f3a-brief'));
    expect(said(MigrationNoticeKind.automationLeftOut), [
      {'name': 'Rule gone', 'what': 'rule', 'reason': 'condition'},
      {'name': 'Rule any', 'what': 'rule', 'reason': 'condition'},
    ]);
  });

  test('what version 1 copied to another agent comes once', () async {
    phone.legacy.config({
      'agent_profiles': [
        {'id': 'a1', 'name': 'Luna', 'workspace': 'agents/a1'},
        {'id': 'a2', 'name': 'Chef', 'workspace': 'agents/a2'},
      ],
      'active_agent_id': 'a1',
    });
    final rules = [
      rule('r1', {'event_type': 'watcher', 'source_pattern': 'w1'}),
    ];
    for (final agent in ['a1', 'a2']) {
      phone.legacy
        ..writeJson('agents/$agent/watcher/watchers.json', [
          shop,
          {...shop, 'id': 'w2'},
          {...shop, 'id': 'odd', 'target': 'ftp://192.168.1.4/state'},
        ])
        ..writeJson('agents/$agent/geofence/fences.json', [
          {'id': 'f1', 'name': 'Home', 'latitude': 52.5, 'longitude': 13.4},
        ])
        ..writeJson('agents/$agent/automation/rules.json', [
          ...rules,
          if (agent == 'a2')
            rule('own', {'event_type': 'watcher', 'source_pattern': 'w2'}),
        ]);
    }
    final jobs = await update();
    expect(jobs.keys, unorderedEquals(['r1', 'w2', 'f1', 'own']));
    expect(jobs['r1']!.state, CronJobState.active);
    // Only this agent has it, and it waits for a copy.
    expect(jobs['own']!.agentId, 'chef');
    expect(said(MigrationNoticeKind.automationLeftOut), hasLength(1));
    expect(
      said(MigrationNoticeKind.routinePaused).map((it) => (it! as Map)['job']),
      unorderedEquals(['w2', 'f1', 'own']),
    );
  });
}
