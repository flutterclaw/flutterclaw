import 'dart:convert';

import 'package:fc_runtime/src/tools/agent/cronjob_tool.dart';

import '../support/tool_fixture.dart';

/// Routines that are finished, and when they are.
void main() {
  late ToolFixture fixture;
  late CallOptions here;
  setUp(() {
    fixture = ToolFixture.create(
      host: FakeHost()..status = const DeviceStatus(timeZone: 'Europe/Madrid'),
    );
    here = CallOptions(sessionId: fixture.session());
  });

  Future<ToolResult> call(JsonMap arguments) async {
    final result = await fixture.call('cronjob_manage', arguments, here);
    expect(result.isError, isFalse, reason: result.text);
    return result;
  }

  Future<CronJob> make(JsonMap arguments) async {
    final made = await call({
      'action': 'create',
      'prompt': 'Say good morning.',
      ...arguments,
    });
    return fixture.kernel.cron.find(made.data.requireStr('job_id'))!;
  }

  CronJob finish(CronJob job, {DateTime? at, int runs = 1}) =>
      fixture.kernel.store.cron.save(
        job.copyWith(
          state: CronJobState.completed,
          nextRunAt: null,
          runCount: runs,
          lastRunAt: at ?? fixture.kernel.now,
          lastStatus: 'ok',
        ),
      );

  test('the list has the last ten that are finished', () async {
    for (var day = 1; day <= 12; day++) {
      finish(
        await make({'name': 'Flight $day', 'schedule': 'in 2h'}),
        at: DateTime.utc(2027, 1, day),
      );
    }
    final paused = await make({'name': 'Paused', 'schedule': '0 9 * * *'});
    await call({'action': 'pause', 'job_id': paused.id});
    await make({'name': 'Daily', 'schedule': '0 8 * * *'});

    final result = await call({'action': 'list'});
    final list = jsonDecode(result.text) as JsonMap;
    expect(
      [for (final job in list['jobs']! as List) (job as JsonMap)['name']],
      ['Daily', 'Paused', for (var day = 12; day > 2; day--) 'Flight $day'],
    );
    expect(list['not_shown'], '2 older ones that are finished');
  });

  test('a list with few of them says nothing of others', () async {
    finish(await make({'schedule': 'in 2h'}));
    final list = jsonDecode((await call({'action': 'list'})).text) as JsonMap;
    expect(list['jobs'], hasLength(1));
    expect(list, isNot(contains('not_shown')));
  });

  group('the number of runs', () {
    Future<String> repeat(CronJob job, int? runs) async =>
        (await call({'action': 'update', 'job_id': job.id, 'repeat': runs}))
            .text;

    int? limitOf(CronJob job) => fixture.kernel.cron.find(job.id)!.repeatLimit;

    test('can be taken away', () async {
      final job = await make({'schedule': '0 8 * * *', 'repeat': 3});
      expect(job.repeatLimit, 3);
      await repeat(job, null);
      expect(limitOf(job), 3);
      expect(await repeat(job, 0), isNot(contains('resume')));
      expect(limitOf(job), isNull);
      await repeat(job, 5);
      expect(limitOf(job), 5);
      // What other programs take for no end.
      await repeat(job, -1);
      expect(limitOf(job), isNull);
    });

    test('is none for a new routine with 0', () async {
      final job = await make({'schedule': '0 8 * * *', 'repeat': 0});
      expect(job.repeatLimit, isNull);
    });

    test('that was reached says how the routine goes on', () async {
      final job = finish(
        await make({'schedule': '0 8 * * *', 'repeat': 3}),
        runs: 3,
      );
      expect(await repeat(job, 0), contains('Call resume with job_id'));
      await call({'action': 'resume', 'job_id': job.id});
      final now = fixture.kernel.cron.find(job.id)!;
      expect(now.state, CronJobState.active);
      expect(now.nextRunAt, isNotNull);
      expect(now.runCount, 3);
    });

    test('that was not why it ended says nothing of it', () async {
      final job = finish(await make({'schedule': '0 8 * * *'}));
      expect(await repeat(job, 3), isNot(contains('Call resume')));
    });

    test('is on the card', () async {
      final job = await make({'schedule': '0 8 * * *', 'repeat': 3});
      String card(JsonMap arguments) => CronjobTool(
        fixture.kernel,
        (_) => const [],
      ).describe(arguments, const Phrases()).action;
      final change = {'action': 'update', 'job_id': job.id};
      expect(card({...change, 'repeat': 5}), contains('Number of runs: 5'));
      expect(
        card({...change, 'repeat': 0}),
        contains('Runs until you stop it'),
      );
      expect(card(change), isNot(contains('uns')));
      expect(
        card({'action': 'create', 'prompt': 'Hello', 'repeat': 3}),
        contains('Number of runs: 3'),
      );
    });
  });
}
