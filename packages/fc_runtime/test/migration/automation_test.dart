import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support.dart';

/// What version 1 stored next to the routines, and what becomes of it.
void main() {
  late UpdatedPhone phone;
  setUp(() {
    phone = UpdatedPhone();
    phone.legacy.config({
      'agent_profiles': [
        {'id': 'a1', 'name': 'Luna', 'workspace': 'agents/a1'},
        {'id': 'a2', 'name': 'Chef', 'workspace': 'agents/a2'},
      ],
      'active_agent_id': 'a1',
    });
  });

  JsonMap watcher(
    String id,
    String target, {
    String type = 'url',
    int minutes = 60,
    bool enabled = true,
  }) => {
    'id': id,
    'name': 'Watch $id',
    'type': type,
    'target': target,
    'interval_minutes': minutes,
    'enabled': enabled,
    'created_at': '2026-06-01T10:00:00.000',
    'last_hash': 'abc',
  };

  JsonMap rule(
    String id,
    String task, {
    String type = '*',
    String source = '',
    String field = '',
    String value = '',
    String? chain,
    String description = '',
  }) => {
    'id': id,
    'name': 'Rule $id',
    if (description.isNotEmpty) 'description': description,
    'condition': {
      'event_type': type,
      if (source.isNotEmpty) 'source_pattern': source,
      if (field.isNotEmpty) 'payload_field': field,
      'operator': 'contains',
      if (value.isNotEmpty) 'value': value,
    },
    'task': task,
    'enabled': true,
    'chain_rule_id': ?chain,
  };

  void write(String agent, String name, List<JsonMap> json) =>
      phone.legacy.writeJson('agents/$agent/$name', json);

  late MigrationReport report;
  Future<Map<String, CronJob>> update() async {
    report = (await phone.migrate())!;
    final runtime = await phone.open();
    return {for (final job in runtime.cron.jobs()) job.id: job};
  }

  List<Map<String, Object>> notices(MigrationNoticeKind kind) => [
    for (final notice in noticesOf(report, kind)) notice.values,
  ];

  test('a watcher and its rule are one routine that goes on', () async {
    write('a1', 'watcher/watchers.json', [
      watcher('w1', 'https://example.com/news', minutes: 5),
      watcher(
        'w2',
        '/data/user/0/app/flutterclaw/agents/a1/notes/list.txt',
        type: 'file',
      ),
      watcher('w3', 'https://example.com/off', enabled: false),
    ]);
    write('a1', 'automation/rules.json', [
      rule('r1', 'Sum it up', type: 'watcher', source: 'w1', chain: 'r2'),
      rule('r2', 'Write it down', type: 'custom'),
      rule('r3', 'Read the list', field: 'watcher_name', value: 'watch w2'),
      rule('r4', 'Look there', source: 'watcher:w3'),
    ]);
    final jobs = await update();
    expect(jobs['r1']!.schedule.toJson(), {
      'kind': 'when',
      'event': 'page',
      'url': 'https://example.com/news',
      'minutes': 5,
    });
    expect(jobs['r1']!.state, CronJobState.active);
    expect(jobs['r1']!.nextRunAt!.isAfter(updateTime), isTrue);
    expect(jobs['r1']!.prompt, 'Sum it up\n\nAfter that: Write it down');
    expect(jobs['r3']!.schedule.toJson()['path'], 'notes/list.txt');
    expect(jobs['r4']!.state, CronJobState.paused);
    expect(jobs.keys, unorderedEquals(['r1', 'r3', 'r4']));
    expect(notices(MigrationNoticeKind.routinePaused), isEmpty);
    // It goes on as a part of the first one, and nothing else is missing.
    expect(notices(MigrationNoticeKind.automationLeftOut), isEmpty);
  });

  test('a place waits for the direction of its rule', () async {
    write('a1', 'geofence/fences.json', [
      {
        'id': 'f1',
        'name': 'Home',
        'latitude': 52.5,
        'longitude': 13.4,
        'radius_meters': 50,
        'enabled': true,
      },
    ]);
    write('a1', 'automation/rules.json', [
      rule('in', 'Hi', type: 'geofence', field: 'transition', value: 'enter'),
      rule('both', 'Note it', type: 'geofence', source: 'f1'),
    ]);
    final jobs = await update();
    final home = jobs['in']!.schedule.toJson();
    expect(home['event'], 'arrive');
    expect(home['radius'], 50);
    expect(jobs['both']!.schedule.toJson()['event'], 'both');
    expect(jobs.values.map((job) => job.state).toSet(), {CronJobState.active});
    expect(notices(MigrationNoticeKind.placeNeedsPermission), hasLength(2));
  });

  test('no more places wait than the phone can watch', () async {
    write('a1', 'geofence/fences.json', [
      for (var i = 0; i < 22; i++)
        {
          'id': 'f${10 + i}',
          'name': 'Place $i',
          'latitude': 50 + i,
          'longitude': 13.4,
          'radius_meters': 200,
          'enabled': true,
        },
    ]);
    write('a1', 'automation/rules.json', [
      for (var i = 0; i < 22; i++)
        rule('r$i', 'Note it', type: 'geofence', source: 'f${10 + i}'),
    ]);
    final jobs = await update();
    expect(jobs, hasLength(22));
    expect(
      jobs.values.where((job) => job.state == CronJobState.active),
      hasLength(20),
    );
    expect(notices(MigrationNoticeKind.routinePaused), [
      {'job': 'r20', 'agent': jobs['r20']!.agentId, 'reason': 'tooMany'},
      {'job': 'r21', 'agent': jobs['r21']!.agentId, 'reason': 'tooMany'},
    ]);
  });

  test('what only noted things is paused, and the user is told', () async {
    write('a1', 'watcher/watchers.json', [
      watcher('w1', 'https://example.com/'),
    ]);
    write('a2', 'watcher/watchers.json', [
      watcher('w9', 'https://example.com/'),
    ]);
    write('a1', 'automation/rules.json', [
      rule('hook', 'Do it', type: 'webhook'),
      rule(
        'route',
        'Pass it on',
        type: 'channelMessage',
        source: 'telegram',
        field: 'text',
        value: 'urgent',
        description: 'Cross-channel route: telegram',
      ),
    ]);
    final jobs = await update();
    expect(jobs.values.map((job) => job.state).toSet(), {CronJobState.paused});
    expect(jobs['route']!.schedule.toJson(), {
      'kind': 'when',
      'event': 'message',
      'channel': 'telegram',
      'text': 'urgent',
    });
    expect(
      {
        for (final values in notices(MigrationNoticeKind.routinePaused))
          values['job']: values['reason'],
      },
      {
        'w1': 'noTask',
        'w9': 'dormant',
        'hook': 'neverRan',
        'route': 'neverRan',
      },
    );
  });

  test('a page at home waits until the user agrees to it', () async {
    write('a1', 'watcher/watchers.json', [
      watcher('home', 'http://192.168.1.4/state'),
    ]);
    write('a1', 'automation/rules.json', [
      rule('r', 'Say it', type: 'watcher', source: 'home'),
    ]);
    final jobs = await update();
    expect(jobs['r']!.state, CronJobState.paused);
    expect(jobs['r']!.schedule.toJson()['home'], isTrue);
    expect(notices(MigrationNoticeKind.routinePaused), [
      {'job': 'r', 'agent': jobs['r']!.agentId, 'reason': 'homePage'},
    ]);
  });

  test('what cannot be taken over is named', () async {
    write('a1', 'watcher/watchers.json', [
      watcher('odd', 'ftp://192.168.1.4/state'),
      watcher('out', '/sdcard/Download/x.txt', type: 'file'),
    ]);
    write('a1', 'geofence/fences.json', [
      {'id': 'f', 'name': 'Nowhere'},
    ]);
    write('a1', 'automation/rules.json', [
      rule('c', 'After a routine', type: 'cron'),
      rule('d', 'Far away', type: 'geofence', field: 'distance_meters'),
    ]);
    phone.legacy.write('agents/a2/automation/rules.json', '{broken');
    expect(await update(), isEmpty);
    expect(notices(MigrationNoticeKind.automationLeftOut), [
      {'name': 'Watch odd', 'what': 'watcher', 'reason': 'address'},
      {'name': 'Watch out', 'what': 'watcher', 'reason': 'outside'},
      {'name': 'Nowhere', 'what': 'fence', 'reason': 'condition'},
      {'name': 'Rule c', 'what': 'rule', 'reason': 'condition'},
      {'name': 'Rule d', 'what': 'rule', 'reason': 'condition'},
    ]);
    expect(notices(MigrationNoticeKind.fileUnreadable), hasLength(1));
  });

  for (final (heartbeat, text, state) in [
    ({'enabled': true}, '# Tasks\n- Look at the mail\n', CronJobState.active),
    ({'enabled': false}, '- Look at the mail\n', CronJobState.paused),
    ({'interval': 0}, '- Look at the mail\n', CronJobState.paused),
    ({'enabled': true}, '# Tasks\n// nothing\n', null),
  ]) {
    test('a heartbeat $heartbeat is ${state?.name} for "$text"', () async {
      phone.legacy
        ..config({
          'agent_profiles': [
            {'id': 'a1', 'name': 'Luna', 'workspace': 'agents/a1'},
          ],
          'active_agent_id': 'a1',
          'heartbeat': heartbeat,
        })
        ..write('agents/a1/HEARTBEAT.md', text);
      final job = (await update())['default-heartbeat'];
      expect(job?.state, state);
      expect(
        notices(MigrationNoticeKind.heartbeatIsRoutine).map((v) => v['isOn']),
        [if (state != null) state == CronJobState.active],
      );
    });
  }
}
