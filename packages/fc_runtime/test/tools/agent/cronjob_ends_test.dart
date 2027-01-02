import 'dart:convert';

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
}
