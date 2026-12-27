import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart' show CronJobState, RunByHand;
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
