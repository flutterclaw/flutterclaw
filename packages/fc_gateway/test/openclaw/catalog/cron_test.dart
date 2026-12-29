import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show LlmFailure;
import 'package:fc_runtime/fc_runtime.dart'
    show
        ChargerConnected,
        CronDraft,
        CronJobState,
        CronTrigger,
        FileChanged,
        NewSession,
        Principal,
        RunByHand,
        RunEvery,
        RunWhen;
import 'package:test/test.dart';

import '../openclaw_lab.dart';

/// The routine the CLI added to the reference, as recorded.
const JsonMap _labJob = {
  'name': 'Lab job',
  'schedule': {'kind': 'every', 'everyMs': 3600000},
  'sessionTarget': 'isolated',
  'payload': {'kind': 'agentTurn', 'message': 'cron says hi'},
};

void main() {
  late Lab lab;
  late Wire wire;
  setUp(() async {
    lab = await Lab.open();
    wire = await lab.operator();
  });

  test('a routine is added, listed, changed and removed', () async {
    final job = await wire.call('cron.add', _labJob);
    final id = job['id']! as String;
    expect(job['enabled'], isTrue);
    expect(job['payload'], containsPair('message', 'cron says hi'));
    expect(job['delivery'], {'mode': 'none'});
    expect(lab.phone.runtime.cron.find(id), isNotNull);
    final added = await wire.event('cron', (e) => e['action'] == 'added');
    expect(added['jobId'], id);

    final list = await wire.call('cron.list');
    expect(list['total'], 1);

    // The Control UI sends the schedule back as it read it.
    final changed = await wire.call('cron.update', {
      'id': id,
      'patch': {'enabled': false, 'schedule': job['schedule']},
    });
    expect(changed['enabled'], isFalse);
    expect((await wire.call('cron.list'))['jobs'], isEmpty);
    final all = await wire.call('cron.list', {'includeDisabled': true});
    expect(all['total'], 1);
    await wire.event('cron', (e) => e['action'] == 'updated');

    expect(await wire.call('cron.remove', {'id': id}), {
      'ok': true,
      'removed': true,
    });
    await wire.event('cron', (e) => e['action'] == 'removed');
    final gone = await wire.refusal('cron.get', {'id': id});
    expect(gone['message'], startsWith('cron job not found: $id.'));
    // The Control UI closes the page of the job when it reads this.
    expect(gone['details'], {'code': 'CRON_JOB_NOT_FOUND', 'jobId': id});
  });

  test('a routine that waits for something is read, and stays one', () async {
    for (final (CronTrigger trigger, schedule) in [
      (
        const FileChanged('list.txt', every: Duration(minutes: 30)),
        containsPair('everyMs', 1800000),
      ),
      (const ChargerConnected(), {'kind': 'cron', 'expr': '59 23 29 2 *'}),
    ]) {
      final cron = lab.phone.runtime.cron;
      final made = await cron.create(
        CronDraft(
          agentId: 'default',
          prompt: 'Look',
          schedule: RunWhen(trigger),
        ),
        by: Principal.owner,
      );
      final job = await wire.call('cron.get', {'id': made.id});
      expect(job['schedule'], schedule);
      expect(job['description'], startsWith('When '));
      expect(job['enabled'], isTrue);
      // The Control UI sends everything back.
      await wire.call('cron.update', {
        'id': made.id,
        'patch': {
          'name': 'Mine',
          'enabled': false,
          'schedule': job['schedule'],
          'description': job['description'],
        },
      });
      final kept = cron.find(made.id)!;
      expect(kept.schedule.toJson(), RunWhen(trigger).toJson());
      expect((kept.name, kept.state), ('Mine', CronJobState.paused));
      await wire.call('cron.update', {
        'id': made.id,
        'patch': {
          'schedule': {'kind': 'every', 'everyMs': 3600000},
        },
      });
      expect(cron.find(made.id)!.schedule, isA<RunEvery>());
    }
  });

  test('a routine without a name is called by what it does', () async {
    final job = await wire.call(
      'cron.add',
      {
        ..._labJob,
        'payload': {
          'kind': 'agentTurn',
          'message': '\n Water the plants \nNow',
        },
      }..removeWhere((key, _) => key == 'name' || key == 'sessionTarget'),
    );
    expect(job['name'], 'Water the plants');
  });

  test('one that only runs by hand looks like a disabled one', () async {
    final job = await wire.call('cron.add', {
      ..._labJob,
      'enabled': false,
      'schedule': {'kind': 'cron', 'expr': '59 23 29 2 *'},
    });
    final id = job['id']! as String;
    expect(job['enabled'], isFalse);
    expect(job['schedule'], {'kind': 'cron', 'expr': '59 23 29 2 *'});
    final kept = lab.phone.runtime.cron.find(id)!;
    expect(kept.schedule, isA<RunByHand>());
    expect(kept.state, CronJobState.active);
    expect((await wire.call('cron.list'))['jobs'], isEmpty);

    final hourly = await wire.call('cron.update', {
      'id': id,
      'patch': {'enabled': true, 'schedule': _labJob['schedule']},
    });
    expect(hourly['enabled'], isTrue);
    final back = await wire.call('cron.update', {
      'id': id,
      'patch': {'enabled': false, 'schedule': job['schedule']},
    });
    expect(back['enabled'], isFalse);
    expect(lab.phone.runtime.cron.find(id)!.state, CronJobState.active);
  });

  test('a routine that runs says so when it is done', () async {
    lab.phone.model.says('Hello from the routine.');
    final job = await wire.call('cron.add', _labJob);
    final id = job['id']! as String;

    final answer = await wire.call('cron.run', {'id': id});
    expect(answer, containsPair('enqueued', true));
    expect(answer['runId'], isA<String>());
    final done = await wire.event('cron', (e) => e['action'] == 'finished');
    expect(done['status'], 'ok');

    final runs = await wire.call('cron.runs', {'id': id});
    final entry = (runs['entries']! as List<Object?>).single! as JsonMap;
    expect(entry['status'], 'ok');
    expect(entry['jobId'], id);
    expect(entry['jobName'], 'Lab job');
    final key = entry['sessionKey']! as String;
    expect(key, 'agent:default:cron:${entry['sessionId']}');
    final history = await wire.call('chat.history', {'sessionKey': key});
    expect(history['sessionId'], entry['sessionId']);
  });

  test('a routine is shown as running while it does', () async {
    lab.phone.model.hangs();
    final id = (await wire.call('cron.add', _labJob))['id']! as String;
    await wire.call('cron.run', {'id': id});

    final started = await wire.event('cron', (e) => e['action'] == 'started');
    final since = started['runAtMs'];
    expect(since, isA<int>());
    expect((started['job']! as JsonMap)['state'], {
      'nextRunAtMs': started['nextRunAtMs'],
      'runningAtMs': since,
    });
    final job = await wire.call('cron.get', {'id': id});
    expect(job['state'], containsPair('runningAtMs', since));
  });

  test('a short list has what clients show of a routine in it', () async {
    lab.phone.model.fails(LlmFailure.auth);
    final id = (await wire.call('cron.add', _labJob))['id']! as String;
    await wire.call('cron.run', {'id': id});
    await wire.event('cron', (e) => e['action'] == 'finished');

    final list = await wire.call('cron.list', {'compact': true});
    final row = (list['jobs']! as List<Object?>).single! as JsonMap;
    expect(row, isNot(contains('payload')));
    expect(row['scheduleKind'], 'every');
    expect(row['lastRunStatus'], 'error');
    expect(row['lastRunError'], isA<String>());
    expect(row['nextRunAtMs'], isA<int>());
    expect(
      DateTime.parse(row['nextRunAt']! as String).millisecondsSinceEpoch,
      row['nextRunAtMs'],
    );
  });

  test('a chat has the routines that were made in it', () async {
    await wire.call('cron.add', _labJob);
    final runtime = lab.phone.runtime;
    final here = await runtime.sessions.ofKey(
      'agent:default:main',
      ifAbsent: const NewSession(requestId: 'here', key: 'agent:default:main'),
      by: Principal.owner,
    );
    final made = await runtime.cron.create(
      CronDraft(
        agentId: 'default',
        name: 'Made here',
        prompt: 'Water the plants.',
        schedule: const RunEvery(Duration(hours: 1)),
        originSessionId: here.id,
      ),
      by: Principal.owner,
    );
    Future<List<Object?>> of(String key) async {
      final list = await wire.call('cron.list', {
        'sessionKey': key,
        'sessionAgentId': 'default',
        'compact': true,
      });
      return [
        for (final job in list['jobs']! as List<Object?>)
          (job! as JsonMap)['id'],
      ];
    }

    expect(await of('agent:default:main'), [made.id]);
    expect(await of('agent:default:other'), isEmpty);
  });

  test('one that runs once stays, whatever the client asks', () async {
    final job = await wire.call('cron.add', {
      ..._labJob,
      'schedule': {'kind': 'at', 'at': '2099-01-01T08:00:00.000Z'},
      'deleteAfterRun': true,
    });
    // Without this the Control UI shows that it will be deleted.
    expect(job['deleteAfterRun'], isFalse);
  });

  test('a run that is not due is not made', () async {
    final job = await wire.call('cron.add', _labJob);
    expect(await wire.call('cron.run', {'id': job['id'], 'mode': 'due'}), {
      'ok': true,
      'ran': false,
      'reason': 'not-due',
    });
  });

  test('what a routine here cannot do is refused', () async {
    for (final change in <JsonMap>[
      {'sessionTarget': 'main'},
      {
        'payload': {'kind': 'systemEvent', 'text': 'x'},
      },
      {
        'payload': {
          'kind': 'agentTurn',
          'message': 'x',
          'toolsAllow': ['read'],
        },
      },
      {
        'delivery': {'mode': 'webhook', 'to': 'https://example.com'},
      },
      {
        'schedule': {'kind': 'every', 'everyMs': 1500},
      },
      {
        'schedule': {'kind': 'on-exit', 'command': 'true'},
      },
      {'idleOnly': true},
      {'agentId': 'nobody'},
    ]) {
      final error = await wire.refusal('cron.add', {..._labJob, ...change});
      expect(error['code'], 'INVALID_REQUEST', reason: '$change: $error');
    }
    expect(lab.phone.runtime.cron.jobs(), isEmpty);
  });

  test('a change made from an old copy is refused', () async {
    final job = await wire.call('cron.add', _labJob);
    final error = await wire.refusal('cron.update', {
      'id': job['id'],
      'expectedConfigRevision': '0',
      'patch': {'name': 'Other'},
    });
    expect(error['message'], contains('changed since it was read'));
  });
}
