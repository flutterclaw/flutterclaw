import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../support/fixture.dart';

/// How many routines there can be.
void main() {
  late Fixture f;
  setUp(() => f = Fixture.create());

  Future<CronJob> create([CronSchedule? schedule]) => f.cron.create(
    CronDraft(
      agentId: 'default',
      prompt: 'Look whether the flight is on time',
      schedule: schedule ?? const RunEvery(Duration(hours: 1)),
    ),
    by: Principal.owner,
  );

  /// Stores [job] as one that did what it was for.
  CronJob finish(CronJob job) => f.kernel.store.cron.save(
    job.copyWith(
      state: CronJobState.completed,
      nextRunAt: null,
      runCount: 1,
      lastRunAt: f.clock.now(),
      lastStatus: 'ok',
    ),
  );

  final isFull = isA<RuntimeRefusal>()
      .having(
        (refusal) => refusal.reason,
        'reason',
        RefusalReason.invalidParams,
      )
      .having(
        (refusal) => refusal.detail,
        'detail',
        'There are already 100 routines that are on or paused. Delete one of '
            'them to make room.',
      );

  test('those that are finished leave room for others', () async {
    final once = RunOnce(f.clock.now().add(const Duration(hours: 2)));
    for (var made = 0; made <= 100; made++) {
      finish(await create(once));
    }
    expect(f.cron.jobs(), hasLength(101));
  });

  test('a paused one takes room, and the refusal says what to do', () async {
    for (var made = 0; made < 99; made++) {
      await create();
    }
    final job = await create();
    await f.cron.save(job.copyWith(state: CronJobState.paused));
    await expectLater(create(), throwsA(isFull));

    await f.cron.delete(job.id);
    await create();
  });

  test('a finished one needs room to go on', () async {
    final over = finish(await create());
    final paused = await f.cron.save(
      (await create()).copyWith(state: CronJobState.paused),
    );
    for (var made = 1; made < 100; made++) {
      await create();
    }
    for (final state in [CronJobState.active, CronJobState.paused]) {
      await expectLater(
        f.cron.save(over.copyWith(state: state)),
        throwsA(isFull),
      );
    }
    expect(f.cron.find(over.id)!.state, CronJobState.completed);
    // What takes no more room than before.
    await f.cron.save(over.copyWith(name: 'Flight'));
    final on = await f.cron.save(paused.copyWith(state: CronJobState.active));

    await f.cron.delete(on.id);
    final again = f.cron.find(over.id)!.copyWith(state: CronJobState.active);
    expect((await f.cron.save(again)).nextRunAt, isNotNull);
  });
}
