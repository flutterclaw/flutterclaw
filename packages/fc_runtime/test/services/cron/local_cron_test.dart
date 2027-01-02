import 'dart:async';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/services/cron/cron_outcome.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../support/fixture.dart';
import '../support/zip.dart';

const DeliveryTarget _chat = DeliveryTarget(channel: 'telegram', chatId: '7');

void main() {
  late Fixture f;
  setUp(() => f = Fixture.create());

  Future<CronJob> create(
    CronSchedule schedule, {
    DeliveryTarget? deliver,
    int? repeatLimit,
    List<String> skills = const [],
  }) => f.cron.create(
    CronDraft(
      agentId: 'default',
      name: 'Report',
      prompt: 'Say what is new',
      schedule: schedule,
      deliver: deliver,
      repeatLimit: repeatLimit,
      skills: skills,
    ),
    by: Principal.owner,
  );

  /// Lets [time] pass and wakes the process, as the timer or the OS would.
  Future<void> pass(Duration time) async {
    f.clock.advance(time);
    f.host.wakes.wake();
    await f.settle();
  }

  CronRun last(CronJob job) => f.cron.runs(job.id).first;
  CronJob reload(CronJob job) => f.cron.find(job.id)!;

  /// Ends the newest run.
  Future<void> finish({
    String text = 'News',
    TurnStatus status = TurnStatus.complete,
    LlmFailure? failure,
    bool isSilent = false,
  }) async {
    f.prompts.finish(
      f.prompts.submitted.last.submissionId,
      text: text,
      status: status,
      failure: failure,
      isSilent: isSilent,
    );
    await f.settle();
  }

  Future<void> fail([LlmFailure failure = LlmFailure.overloaded]) =>
      finish(text: '', status: TurnStatus.error, failure: failure);

  const hourly = RunEvery(Duration(hours: 1));

  group('a run', () {
    test('has a session of its own and works for the system', () async {
      f.cron.start();
      final job = await create(hourly, deliver: _chat, skills: ['gone']);
      expect(job.nextRunAt, DateTime.utc(2027, 1, 4, 10));
      await pass(const Duration(hours: 1));

      final prompt = f.prompts.submitted.single;
      final session = f.sessions.find(prompt.sessionId)!;
      expect(session.source, SessionSource.cron);
      expect(session.isHidden, isFalse);
      expect(session.title, 'Report');
      expect(f.prompts.authors.single, Principal.system);
      expect(prompt.text, 'Say what is new');
      expect(prompt.deliver?.chatId, '7');
      expect(prompt.context, contains('[SILENT]'));
      expect(prompt.context, contains('never translated'));
      expect(prompt.context, contains('could not be checked, say so'));
      expect(prompt.context, contains('gone'));
      expect(prompt.context, endsWith(']'));
      expect(last(job).status, 'running');
      expect(last(job).sessionId, session.id);

      await finish();
      expect(last(job).status, 'ok');
      expect(last(job).summary, 'News');
      expect(reload(job).runCount, 1);
      expect(reload(job).lastSessionId, session.id);
      expect(reload(job).nextRunAt, DateTime.utc(2027, 1, 4, 11));
      // The reply goes to the chat, so there is nothing to notify about.
      expect(f.host.notifier.visible, isEmpty);
    });

    test('says which of its skills it has to do without', () async {
      for (final name in ['tea', 'milk']) {
        await f.skills.write('default', name, skillText(name));
      }
      await f.skills.setEnabled('default', 'tea', enabled: false);
      f.cron.start();
      await create(hourly, skills: ['tea', 'milk']);
      await pass(const Duration(hours: 1));
      expect(
        f.prompts.submitted.single.context,
        contains('deleted, turned off or blocked: tea. Mention it'),
      );
    });

    test('has its next time on disk before it starts', () async {
      f.cron.start();
      final job = await create(hourly);
      DateTime? stored;
      f.prompts.onSubmit = (_) => stored = f.kernel.store.cron.nextRunAt();
      await pass(const Duration(hours: 1));
      expect(stored, DateTime.utc(2027, 1, 4, 11));
      expect(reload(job).nextRunAt, stored);
    });

    test('that ends before submit returns is not lost', () async {
      f.cron.start();
      final job = await create(hourly);
      f.prompts.onSubmit = (prompt) =>
          f.prompts.finish(prompt.submissionId, text: 'Quick');
      await pass(const Duration(hours: 1));
      expect(last(job).status, 'ok');
      expect(last(job).summary, 'Quick');
    });

    test('without a chat notifies, unless it is silent', () async {
      f.cron.start();
      final job = await create(hourly);
      await pass(const Duration(hours: 1));
      await finish(text: '[SILENT]', isSilent: true);
      expect(last(job).status, 'silent');
      expect(f.host.notifier.visible, isEmpty);
      await pass(const Duration(hours: 1));
      await finish(text: 'Rain at noon');
      expect(f.host.notifier.visible.values.single.kind, NoticeKind.routine);
      expect(f.host.notifier.visible.values.single.body, 'Rain at noon');
    });

    test('without a chat notifies when it has failed', () async {
      f.cron.start();
      final job = await create(hourly);
      await pass(const Duration(hours: 1));
      await finish(text: '[CRON_FAILURE] No calendar.');
      expect(last(job).status, 'error');
      final notice = f.host.notifier.visible.values.single;
      expect(notice.kind, NoticeKind.failure);
      expect(notice.body, last(job).error);
    });

    test('does not start while the one before is going', () async {
      f.cron.start();
      final job = await create(hourly);
      await pass(const Duration(hours: 1));
      await pass(const Duration(hours: 1));
      expect(f.prompts.submitted, hasLength(1));
      expect(f.cron.runs(job.id).map((run) => run.status), [
        'missed',
        'running',
      ]);
      await finish();
      expect(reload(job).nextRunAt, DateTime.utc(2027, 1, 4, 12));
    });

    test('ends when its session or its prompt is taken away', () async {
      f.cron.start();
      final job = await create(hourly);
      await pass(const Duration(hours: 1));
      final sessionId = f.prompts.submitted.single.sessionId;
      await f.sessions.mutate(
        SessionMutation(
          sessionId: sessionId,
          requestId: 'x',
          change: const DeleteSession(),
        ),
        by: Principal.owner,
      );
      await f.settle();
      expect(last(job).status, 'interrupted');
      expect(reload(job).state, CronJobState.active);
    });
  });

  group('time', () {
    test('nothing is armed while there is no job', () async {
      final timers = <Duration>[];
      await runZoned(
        () async {
          f.cron.start();
          await f.settle();
          expect(timers, isEmpty);
          expect(f.host.wakes.changes, 0);
          final job = await create(hourly);
          await create(const RunEvery(Duration(hours: 5)));
          // One timer and one wake-up, for the first job only.
          expect(timers, [const Duration(hours: 1)]);
          expect(f.host.wakes.at, DateTime.utc(2027, 1, 4, 10));
          expect(f.host.wakes.changes, 1);
          await f.cron.delete(job.id);
          expect(f.host.wakes.at, DateTime.utc(2027, 1, 4, 14));
        },
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, body) {
            if (duration > Duration.zero) timers.add(duration);
            return parent.createTimer(zone, duration, body);
          },
        ),
      );
    });

    test('runs by its own timer', () async {
      f.cron.start();
      await create(RunOnce(f.clock.now().add(const Duration(minutes: 1))));
      f.clock.advance(const Duration(minutes: 2));
      // Any change arms the timer again, now with no time to wait.
      await f.config.patch({
        'cron': {'enabled': false},
      });
      await f.config.patch({
        'cron': {'enabled': true},
      });
      await f.settle();
      expect(f.prompts.submitted, hasLength(1));
    });

    test('a phone that was off for three days catches up once', () async {
      f.cron.start();
      final daily = await create(const RunOnCron('0 9 * * *'));
      final often = await create(const RunEvery(Duration(minutes: 30)));
      await f.restart();
      f.clock.advance(const Duration(days: 3, hours: 5, minutes: 7));
      f.cron.start();
      await f.settle();
      expect(f.prompts.submitted, hasLength(2));
      expect(f.cron.runs(daily.id), hasLength(1));
      expect(f.cron.runs(often.id), hasLength(1));
      expect(
        f.prompts.submitted.last.context,
        contains('was due at 2027-01-05 09:00'),
      );
      expect(reload(daily).nextRunAt, DateTime.utc(2027, 1, 8, 9));
      expect(reload(often).nextRunAt, DateTime.utc(2027, 1, 7, 14, 30));
    });

    test('no catch-up right before the regular run', () async {
      f.cron.start();
      final job = await create(const RunOnCron('0 9 * * *'));
      await f.restart();
      f.clock.jumpTo(DateTime.utc(2027, 1, 7, 8, 55));
      f.cron.start();
      await f.settle();
      expect(f.prompts.submitted, isEmpty);
      expect(last(job).status, 'missed');
      await pass(const Duration(minutes: 5));
      expect(f.prompts.submitted, hasLength(1));
    });

    test('jobs follow the phone to another time zone', () async {
      f.cron.start();
      final floating = await create(const RunOnCron('0 9 * * *'));
      final fixed = await create(
        const RunOnCron('0 9 * * *', timeZone: 'Europe/Madrid'),
      );
      expect(reload(fixed).nextRunAt, DateTime.utc(2027, 1, 5, 8));
      f.host.status = _inZone('America/New_York');
      await f.settle();
      expect(reload(floating).nextRunAt, DateTime.utc(2027, 1, 4, 14));
      expect(reload(fixed).nextRunAt, DateTime.utc(2027, 1, 5, 8));
    });

    test('a zone that changed while the app was closed counts too', () async {
      f.cron.start();
      final job = await create(const RunOnCron('0 9 * * *'));
      await f.restart();
      f.host.status = _inZone('Asia/Tokyo');
      f.cron.start();
      expect(reload(job).nextRunAt, DateTime.utc(2027, 1, 5));
    });

    test('nothing runs while jobs are turned off', () async {
      f.cron.start();
      await create(hourly);
      await f.config.patch({
        'cron': {'enabled': false},
      });
      expect(f.host.wakes.at, isNull);
      await pass(const Duration(hours: 3));
      expect(f.prompts.submitted, isEmpty);
      await f.config.patch({
        'cron': {'enabled': true},
      });
      await f.settle();
      expect(f.prompts.submitted, hasLength(1));
    });
  });

  group('a clock that was wrong', () {
    test('does not leave the jobs waiting for a date far ahead', () async {
      f.cron.start();
      final daily = await create(const RunOnCron('0 9 * * *'));
      final often = await create(hourly);
      // The phone was a year ahead for a moment, and then is corrected.
      f.clock.jumpTo(DateTime.utc(2028, 1, 4, 9, 30));
      f.host.wakes.wake();
      await f.settle();
      await finish();
      await finish();
      f.clock.jumpTo(DateTime.utc(2027, 1, 4, 9, 30));
      f.host.wakes.wake();
      await f.settle();
      expect(reload(daily).nextRunAt, DateTime.utc(2027, 1, 5, 9));
      expect(reload(often).nextRunAt, DateTime.utc(2027, 1, 4, 10));
      expect(f.host.wakes.at, DateTime.utc(2027, 1, 4, 10));
    });

    test('set back a little does not repeat a run', () async {
      f.cron.start();
      final job = await create(const RunOnCron('0 9 * * *'));
      await pass(const Duration(days: 1));
      await finish();
      f.clock.jumpTo(DateTime.utc(2027, 1, 5, 8));
      f.host.wakes.wake();
      await f.settle();
      f.clock.advance(const Duration(hours: 1));
      f.host.wakes.wake();
      await f.settle();
      expect(f.prompts.submitted, hasLength(1));
      expect(reload(job).nextRunAt, DateTime.utc(2027, 1, 6, 9));
    });

    test('before the job was created keeps the beat of an interval', () async {
      f.cron.start();
      final job = await create(hourly);
      f.clock.jumpTo(DateTime.utc(2027, 1, 1, 9, 30));
      f.host.wakes.wake();
      await f.settle();
      expect(reload(job).nextRunAt, DateTime.utc(2027, 1, 1, 10));
    });
  });

  test('a zone that the phone tells late still counts', () async {
    f.host.status = const DeviceStatus(platform: 'linux');
    f.cron.start();
    final job = await create(const RunOnCron('0 9 * * *'));
    expect(job.nextRunAt, DateTime.utc(2027, 1, 5, 9));
    f.host.status = _inZone('Europe/Madrid');
    await f.settle();
    expect(reload(job).nextRunAt, DateTime.utc(2027, 1, 5, 8));
  });

  test('what came due while the app slept runs when it returns', () async {
    f.cron.start();
    await create(hourly);
    // No alarm of the system, and the timer did not count the sleep.
    f.clock.advance(const Duration(hours: 2));
    f.host.status = const DeviceStatus(platform: 'linux', timeZone: 'UTC');
    await f.settle();
    expect(f.prompts.submitted, hasLength(1));
  });

  test('a run that cannot be stored is tried again later', () async {
    final timers = <Duration>[];
    final errors = <Object>[];
    await runZonedGuarded(
      () async {
        f.cron.start();
        final job = await create(hourly);
        // As on a full disk: nothing can be written.
        f.kernel.store.execute(
          'CREATE TEMP TRIGGER full BEFORE INSERT ON cron_runs '
          "BEGIN SELECT RAISE(ABORT, 'database or disk is full'); END",
        );
        timers.clear();
        await pass(const Duration(hours: 1));
        expect(f.prompts.submitted, isEmpty);
        // Not at once again, which would spin.
        expect(timers, [const Duration(minutes: 1)]);
        f.kernel.store.execute('DROP TRIGGER full');
        await pass(const Duration(minutes: 1));
        expect(f.prompts.submitted, hasLength(1));
        expect(reload(job).nextRunAt, DateTime.utc(2027, 1, 4, 11));
      },
      (error, stack) => errors.add(error),
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, body) {
          if (duration > Duration.zero) timers.add(duration);
          return parent.createTimer(zone, duration, body);
        },
      ),
    );
    expect(errors, isEmpty);
  });

  group('failures', () {
    test('are retried after 1, 5 and 30 minutes', () async {
      f.cron.start();
      final job = await create(const RunOnCron('0 0 1 * *'));
      await pass(const Duration(days: 28));
      for (final minutes in [1, 5, 30]) {
        await fail();
        expect(last(job).status, 'error');
        expect(
          reload(job).nextRunAt,
          f.clock.now().add(Duration(minutes: minutes)),
        );
        await pass(Duration(minutes: minutes));
      }
      await fail();
      expect(reload(job).nextRunAt, DateTime.utc(2027, 3));
      expect(reload(job).state, CronJobState.active);
      expect(
        reload(job).lastError,
        startsWith('The AI provider is overloaded'),
      );
    });

    test('a retry never comes later than the regular run', () async {
      f.cron.start();
      final job = await create(const RunEvery(Duration(minutes: 2)));
      await pass(const Duration(minutes: 2));
      await fail();
      await pass(const Duration(minutes: 1));
      await fail();
      // Five minutes would be the delay; the beat comes first.
      expect(reload(job).nextRunAt, DateTime.utc(2027, 1, 4, 9, 4));
    });

    test('five in a row pause the job and say so', () async {
      f.cron.start();
      final job = await create(hourly);
      for (var i = 0; i < maxCronFailures; i++) {
        expect(reload(job).state, CronJobState.active);
        f.clock.jumpTo(reload(job).nextRunAt!);
        f.host.wakes.wake();
        await f.settle();
        await finish(text: '[CRON_FAILURE] No calendar.');
      }
      expect(reload(job).state, CronJobState.paused);
      expect(reload(job).nextRunAt, isNull);
      expect(f.host.wakes.at, isNull);
      expect(f.host.notifier.visible.values.single.kind, NoticeKind.failure);

      final resumed = await f.cron.save(
        reload(job).copyWith(state: CronJobState.active),
      );
      expect(resumed.nextRunAt!.isAfter(f.clock.now()), isTrue);
      expect(f.kernel.store.cron.failureStreak(job.id), 0);
    });

    test('a success ends the streak', () async {
      f.cron.start();
      final job = await create(hourly);
      await pass(const Duration(hours: 1));
      await fail();
      await pass(const Duration(minutes: 1));
      await finish();
      expect(f.kernel.store.cron.failureStreak(job.id), 0);
      expect(reload(job).lastError, isNull);
      expect(reload(job).nextRunAt, DateTime.utc(2027, 1, 4, 11));
    });

    test('a wrong key is not tried again a minute later', () async {
      f.cron.start();
      final job = await create(hourly);
      await pass(const Duration(hours: 1));
      await fail(LlmFailure.auth);
      expect(reload(job).nextRunAt, DateTime.utc(2027, 1, 4, 11));
    });

    test('the failure sign of the model counts', () async {
      f.cron.start();
      final job = await create(hourly);
      await pass(const Duration(hours: 1));
      await finish(text: '[CRON_FAILURE]\nThe site is down');
      expect(last(job).status, 'error');
      expect(last(job).error, 'The site is down');
    });

    test('of the old example in another language asks no model when there is '
        'nothing to do', () async {
      f.cron.start();
      final job = await f.cron.create(
        const CronDraft(
          agentId: 'default',
          name: 'Revisar',
          prompt:
              'Lee HEARTBEAT.md en el espacio de trabajo y haz lo que dice, en '
              'la medida en que toque ahora. Si no hay nada que hacer ni nada '
              'que yo deba saber, responde con [SILENT].',
          schedule: hourly,
        ),
        by: Principal.owner,
      );
      await pass(const Duration(hours: 1));
      expect(f.prompts.submitted, isEmpty);
      expect(last(job).status, 'silent');
    });

    test(
      'that only names the file of the heartbeat is asked as ever',
      () async {
        f.cron.start();
        await f.cron.create(
          const CronDraft(
            agentId: 'default',
            name: 'Notes',
            prompt: 'Add the news to HEARTBEAT.md, then reply with [SILENT].',
            schedule: hourly,
          ),
          by: Principal.owner,
        );
        await pass(const Duration(hours: 1));
        expect(f.prompts.submitted, hasLength(1));
      },
    );

    test('a refused prompt is a failure as well', () async {
      f.cron.start();
      final job = await create(hourly);
      f.prompts.failure = const RuntimeRefusal(
        RefusalReason.queueHeld,
        detail: 'Too much to do',
      );
      await pass(const Duration(hours: 1));
      expect(last(job).status, 'error');
      expect(last(job).error, contains('Too much to do'));
    });
  });

  group('once', () {
    final at = DateTime.utc(2027, 1, 4, 10);

    test('completes after it ran', () async {
      f.cron.start();
      final job = await create(RunOnce(at));
      await pass(const Duration(hours: 1));
      await finish();
      expect(reload(job).state, CronJobState.completed);
      expect(reload(job).nextRunAt, isNull);
      expect(f.host.wakes.at, isNull);
    });

    test('is tried again and never lost silently', () async {
      f.cron.start();
      final job = await create(RunOnce(at));
      await pass(const Duration(hours: 1));
      await fail();
      expect(reload(job).state, CronJobState.active);
      expect(reload(job).nextRunAt, at.add(const Duration(minutes: 1)));
      await pass(const Duration(minutes: 1));
      await fail(LlmFailure.auth);
      expect(reload(job).state, CronJobState.paused);
      expect(reload(job).lastStatus, 'error');
      expect(f.host.notifier.visible, hasLength(1));
    });

    test('is paused with a notice when it was interrupted', () async {
      f.cron.start();
      final job = await create(RunOnce(at));
      await pass(const Duration(hours: 1));
      await finish(text: '', status: TurnStatus.interrupted);
      expect(reload(job).state, CronJobState.paused);
      expect(reload(job).runCount, 0);
      expect(f.host.notifier.visible.values.single.kind, NoticeKind.failure);
    });

    test('waits for a run that was started by hand', () async {
      f.cron.start();
      final job = await create(RunOnce(at));
      await f.cron.trigger(job.id, requestId: '1', by: Principal.owner);
      await f.settle();
      await pass(const Duration(hours: 1));
      expect(reload(job).nextRunAt, at.add(const Duration(minutes: 1)));
      await finish();
      expect(reload(job).state, CronJobState.active);
      await pass(const Duration(minutes: 1));
      expect(f.prompts.submitted, hasLength(2));
      await finish();
      expect(reload(job).state, CronJobState.completed);
    });

    test('runs late when the phone was off', () async {
      f.cron.start();
      final job = await create(RunOnce(at));
      await f.restart();
      f.clock.advance(const Duration(days: 2));
      f.cron.start();
      await f.settle();
      expect(f.prompts.submitted, hasLength(1));
      await finish();
      expect(reload(job).state, CronJobState.completed);
    });
  });

  test('a job with a limit completes when it is reached', () async {
    f.cron.start();
    final job = await create(hourly, repeatLimit: 2);
    await pass(const Duration(hours: 1));
    await finish();
    expect(reload(job).state, CronJobState.active);
    await pass(const Duration(hours: 1));
    await finish();
    expect(reload(job).state, CronJobState.completed);
    expect(reload(job).runCount, 2);
  });

  group('a phone that is almost empty', () {
    void battery(int percent, {bool isCharging = false}) =>
        f.host.status = DeviceStatus(
          timeZone: 'UTC',
          batteryPercent: percent,
          isCharging: isCharging,
        );

    test('lets a job wait, and runs it once when it recovers', () async {
      f.cron.start();
      final job = await create(hourly);
      battery(4);
      final announced = <Catalog>[];
      f.kernel.events.stream.listen((event) {
        if (event is CatalogChanged) announced.add(event.catalog);
      });
      await pass(const Duration(hours: 1));
      await pass(const Duration(hours: 3, minutes: 5));

      expect(f.prompts.submitted, isEmpty);
      expect(f.cron.runs(job.id), isEmpty);
      // It is still due, and whoever looks can see why it did not run.
      expect(reload(job).nextRunAt, DateTime.utc(2027, 1, 4, 10));
      expect(f.cron.waitingFor(reload(job)), CronHold.emptyBattery);
      expect(announced, [Catalog.cron]);

      battery(5, isCharging: true);
      await f.settle();
      expect(f.prompts.submitted, hasLength(1));
      expect(f.prompts.submitted.single.context, contains('is late'));
      expect(last(job).scheduledFor, DateTime.utc(2027, 1, 4, 10));
      expect(f.cron.waitingFor(reload(job)), isNull);
      expect(reload(job).nextRunAt, DateTime.utc(2027, 1, 4, 14));
      await finish();
      await f.settle();
      expect(f.prompts.submitted, hasLength(1));
    });

    test('is woken once an hour to look, not kept busy', () async {
      final time = FakeTime(f.clock.now());
      await time.run(() async {
        f.cron.start();
        final job = await create(hourly);
        await create(RunOnce(DateTime.utc(2027, 1, 4, 11, 30)));
        battery(4);
        f.clock.advance(const Duration(hours: 1));
        await time.elapse(const Duration(hours: 1));
        expect(time.wakes, hasLength(1));
        expect(f.cron.waitingFor(reload(job)), isNotNull);
        // The process hears of the next job by a timer, and one that has ended
        // is woken by the phone to look at the battery.
        expect(time.running, [startsWith('services/cron/cron_alarm.dart')]);
        expect(f.host.wakes.at, DateTime.utc(2027, 1, 4, 11));
        final before = f.host.wakes.changes;
        for (var i = 0; i < 20; i++) {
          battery(4);
        }
        expect(f.host.wakes.changes, before);

        f.clock.advance(const Duration(minutes: 61));
        f.host.wakes.wake();
        await f.settle();
        expect(f.host.wakes.at, DateTime.utc(2027, 1, 4, 11, 30));
        f.clock.advance(const Duration(minutes: 30));
        f.host.wakes.wake();
        await f.settle();
        // All of them wait, so nothing but the next look is left.
        expect(time.running, isEmpty);
        expect(f.host.wakes.at, isNotNull);
        expect(f.host.wakes.at!.isAfter(f.clock.now()), isTrue);
      });
    });

    test('still runs what somebody starts by hand', () async {
      f.cron.start();
      final job = await create(hourly);
      battery(3);
      await f.cron.trigger(job.id, requestId: 'now', by: Principal.owner);
      await f.settle();
      expect(f.prompts.submitted, hasLength(1));
    });

    test('says nothing about jobs that are turned off or not due', () async {
      f.cron.start();
      final job = await create(hourly);
      battery(3);
      expect(f.cron.waitingFor(job), isNull);
      await pass(const Duration(hours: 1));
      expect(f.cron.waitingFor(reload(job)), isNotNull);
      final paused = reload(job).copyWith(state: CronJobState.paused);
      expect(f.cron.waitingFor(paused), isNull);
      await f.config.patch({
        'cron': {'enabled': false},
      });
      expect(f.cron.waitingFor(reload(job)), isNull);
      expect(f.host.wakes.at, isNull);
    });
  });

  group('a phone without a network', () {
    void network({required bool isOnline}) => f.host.status = DeviceStatus(
      timeZone: 'UTC',
      batteryPercent: 80,
      isOnline: isOnline,
    );

    test('lets a job wait, and runs it once when it is back', () async {
      await f.config.patch({
        'model': {'default': 'openai/gpt-5.2'},
      });
      f.cron.start();
      final job = await create(hourly);
      network(isOnline: false);
      await pass(const Duration(hours: 1));
      await pass(const Duration(hours: 8));
      expect(f.prompts.submitted, isEmpty);
      expect(f.cron.waitingFor(reload(job)), CronHold.offline);
      expect(reload(job).state, CronJobState.active);

      network(isOnline: true);
      await f.settle();
      expect(f.prompts.submitted, hasLength(1));
      expect(f.cron.waitingFor(reload(job)), isNull);
      expect(reload(job).nextRunAt, DateTime.utc(2027, 1, 4, 19));
    });

    test('does not hold back a job whose model is near', () async {
      f.cron.start();
      await f.config.patch({
        'providers': {
          'home': {'base_url': 'http://192.168.1.20:11434/v1'},
        },
        'model': {'default': 'home/llama3.2'},
      });
      await create(hourly);
      network(isOnline: false);
      await pass(const Duration(hours: 1));
      expect(f.prompts.submitted, hasLength(1));
    });

    test('holds it back while the server that is near is off', () async {
      f.cron.start();
      await f.config.patch({
        'providers': {
          'home': {
            'base_url': 'http://192.168.1.20:11434/v1',
            'enabled': false,
          },
        },
        'model': {'default': 'home/llama3.2'},
      });
      final job = await create(hourly);
      network(isOnline: false);
      await pass(const Duration(hours: 1));
      expect(f.prompts.submitted, isEmpty);
      expect(f.cron.waitingFor(reload(job)), CronHold.offline);
    });

    test('is never the reason to pause a job', () async {
      f.cron.start();
      final job = await create(hourly);
      final once = await create(RunOnce(DateTime.utc(2027, 1, 4, 9, 30)));
      // Behind a sign-in page of a hotel the phone counts as online.
      for (var hour = 0; hour < 9; hour++) {
        await pass(const Duration(hours: 1));
        for (final prompt in f.prompts.submitted) {
          f.prompts.finish(
            prompt.submissionId,
            text: '',
            status: TurnStatus.error,
            failure: LlmFailure.network,
          );
        }
        await f.settle();
      }
      expect(reload(job).state, CronJobState.active);
      expect(reload(once).state, CronJobState.active);

      // Neither is it one of the failures that do.
      f.clock.jumpTo(reload(job).nextRunAt!);
      f.host.wakes.wake();
      await f.settle();
      f.prompts.finish(
        f.prompts.submitted
            .lastWhere(
              (prompt) => prompt.submissionId == f.cron.runs(job.id).first.id,
            )
            .submissionId,
        text: '',
        status: TurnStatus.error,
        failure: LlmFailure.overloaded,
      );
      await f.settle();
      expect(reload(job).lastStatus, 'error');
      expect(reload(job).state, CronJobState.active);
    });

    test('does not repeat for ever what a model had begun', () async {
      f.cron.start();
      final once = await create(RunOnce(DateTime.utc(2027, 1, 4, 9, 30)));
      while (reload(once).state == CronJobState.active) {
        f.clock.jumpTo(reload(once).nextRunAt!);
        f.host.wakes.wake();
        await f.settle();
        f.prompts.finish(
          f.prompts.submitted.last.submissionId,
          text: '',
          status: TurnStatus.error,
          failure: LlmFailure.network,
          usage: const LlmUsage(calls: 1),
        );
        await f.settle();
        expect(f.prompts.submitted.length, lessThan(6));
      }
      expect(reload(once).state, CronJobState.paused);
    });

    test('does not hold back a job that can use a model nearby', () async {
      f.cron.start();
      await f.config.patch({
        'providers': {
          'home': {'base_url': 'http://192.168.1.20:11434/v1'},
        },
        'model': {
          'default': 'openai/gpt-5.2',
          'fallbacks': ['home/llama3.2'],
        },
      });
      expect(f.kernel.models.defaultFallbacks, isNotEmpty);
      await create(hourly);
      network(isOnline: false);
      await pass(const Duration(hours: 1));
      expect(f.prompts.submitted, hasLength(1));
    });
  });

  group('the end of the process', () {
    test('before the prompt was stored repeats the run', () async {
      f.cron.start();
      final job = await create(hourly);
      // What a crash right after the bookkeeping leaves behind.
      f.clock.advance(const Duration(hours: 1));
      f.kernel.store.cron
        ..save(reload(job).copyWith(nextRunAt: DateTime.utc(2027, 1, 4, 11)))
        ..beginRun(
          id: 'run-1',
          jobId: job.id,
          requestId: 'at:1',
          scheduledFor: DateTime.utc(2027, 1, 4, 10),
          now: f.clock.now(),
        );
      await f.restart();
      f.cron.start();
      await f.settle();
      expect(f.cron.runs(job.id).map((run) => run.status), [
        'running',
        'missed',
      ]);
      expect(f.prompts.submitted, hasLength(1));
    });

    test('during the turn follows the turn that goes on', () async {
      f.cron.start();
      final job = await create(hourly);
      await pass(const Duration(hours: 1));
      final prompt = f.prompts.submitted.single;
      await f.restart();
      f.cron.start();
      await f.settle();
      expect(f.prompts.submitted, isEmpty, reason: 'not submitted again');
      expect(last(job).status, 'running');
      f.prompts.submitted.add(prompt);
      await finish(text: 'After the restart');
      expect(last(job).status, 'ok');
      expect(last(job).summary, 'After the restart');
    });

    test('with a turn of unknown outcome interrupts the run', () async {
      f.cron.start();
      final job = await create(hourly);
      await pass(const Duration(hours: 1));
      final prompt = f.prompts.submitted.single;
      final store = f.kernel.store;
      final claimed = store.admissions.claimNext(
        prompt.sessionId,
        epoch: 1,
        turnId: 't',
        now: f.clock.now(),
      )!;
      store.admissions.markUnknown(claimed.admission.id);
      await f.restart();
      f.cron.start();
      await f.settle();
      expect(last(job).status, 'interrupted');
      expect(f.prompts.submitted, isEmpty);
      expect(reload(job).nextRunAt, DateTime.utc(2027, 1, 4, 11));
    });

    test('while draining does not count as a failure', () async {
      f.cron.start();
      final job = await create(hourly);
      f.kernel.phase = RuntimePhase.draining;
      final run = await f.cron.trigger(
        job.id,
        requestId: 'now',
        by: Principal.owner,
      );
      await f.settle();
      expect(f.kernel.store.cron.findRun(run.id)!.status, 'running');
      expect(f.kernel.store.cron.failureStreak(job.id), 0);
    });
  });

  group('by hand', () {
    test('the same request runs once', () async {
      f.cron.start();
      final job = await create(hourly);
      Future<CronRun> trigger() => f.cron.trigger(
        job.id,
        requestId: 'tap',
        extraPrompt: 'Only today',
        by: Principal.owner,
      );
      final run = await trigger();
      expect((await trigger()).id, run.id);
      await f.settle();
      expect(f.prompts.submitted.single.text, 'Say what is new\n\nOnly today');
      await finish();
      expect((await trigger()).status, 'ok');
      expect(f.prompts.submitted, hasLength(1));
    });

    test('does not touch the schedule or the count', () async {
      f.cron.start();
      final job = await create(hourly, repeatLimit: 1);
      await f.cron.trigger(job.id, requestId: '1', by: Principal.owner);
      await f.settle();
      await fail();
      expect(reload(job).nextRunAt, job.nextRunAt);
      expect(reload(job).runCount, 0);
      expect(reload(job).state, CronJobState.active);
      expect(f.kernel.store.cron.failureStreak(job.id), 0);
    });

    test('is refused while the job runs', () async {
      f.cron.start();
      final job = await create(hourly);
      await f.cron.trigger(job.id, requestId: '1', by: Principal.owner);
      expect(
        () => f.cron.trigger(job.id, requestId: '2', by: Principal.owner),
        refusedWith(RefusalReason.sessionBusy),
      );
    });
  });

  test('a routine only for starting by hand is on, but never due', () async {
    f.cron.start();
    final job = await create(const RunByHand());
    expect(job.state, CronJobState.active);
    expect(job.nextRunAt, isNull);
    await pass(const Duration(days: 900));
    expect(f.prompts.submitted, isEmpty);

    await f.cron.trigger(job.id, requestId: 'a', by: Principal.owner);
    await f.settle();
    await fail();
    expect(last(job).status, 'error');
    expect(reload(job).state, CronJobState.active);
    expect(reload(job).nextRunAt, isNull, reason: 'the user starts it again');

    final hourlyNow = await f.cron.save(reload(job).copyWith(schedule: hourly));
    expect(hourlyNow.nextRunAt, isNotNull);
    final byHand = await f.cron.save(
      hourlyNow.copyWith(schedule: const RunByHand()),
    );
    expect(byHand.nextRunAt, isNull);
  });

  group('editing', () {
    test('during a run survives the end of the run', () async {
      f.cron.start();
      final job = await create(hourly);
      await pass(const Duration(hours: 1));
      final edited = await f.cron.save(
        reload(job).copyWith(
          name: 'Weather',
          prompt: 'Say how the weather is',
          schedule: const RunEvery(Duration(hours: 6)),
        ),
      );
      await finish();
      final now = reload(job);
      expect(now.name, 'Weather');
      expect(now.prompt, 'Say how the weather is');
      expect(now.nextRunAt, edited.nextRunAt);
      expect(now.revision, edited.revision);
      expect(now.lastStatus, 'ok');
    });

    test('a stale copy is refused', () async {
      final job = await create(hourly);
      await f.cron.save(job.copyWith(name: 'A'));
      expect(
        () => f.cron.save(job.copyWith(name: 'B')),
        refusedWith(RefusalReason.revisionConflict),
      );
      expect(reload(job).name, 'A');
    });

    test('a new name does not move the next run', () async {
      final job = await create(hourly);
      f.clock.advance(const Duration(minutes: 20));
      final saved = await f.cron.save(job.copyWith(name: 'A'));
      expect(saved.nextRunAt, job.nextRunAt);
    });

    test('deleting stops the run', () async {
      f.cron.start();
      final job = await create(hourly);
      await pass(const Duration(hours: 1));
      await f.cron.delete(job.id);
      expect(f.prompts.all.single.outcome, AdmissionOutcome.cancelled);
      await finish();
      expect(f.cron.find(job.id), isNull);
    });
  });

  group('refuses', () {
    test('jobs that a stranger or another job wants to plant', () {
      for (final surface in [
        Surface.scheduled,
        Surface.group,
        Surface.peer,
        Surface.subagent,
      ]) {
        expect(
          () => f.cron.create(
            const CronDraft(agentId: 'default', prompt: 'x', schedule: hourly),
            by: Principal(id: 'x', surface: surface),
          ),
          refusedWith(RefusalReason.permissionDenied),
        );
      }
    });

    test('what can never run', () {
      for (final schedule in [
        RunOnce(DateTime.utc(2026)),
        const RunEvery(Duration(seconds: 10)),
        const RunOnCron('0 0 30 2 *'),
        const RunOnCron('nonsense'),
        const RunOnCron('0 9 * * *', timeZone: 'Mars/Base'),
      ]) {
        expect(
          () => create(schedule),
          refusedWith(RefusalReason.invalidParams),
        );
        expect(
          () => f.cron.preview(schedule),
          refusedWith(RefusalReason.invalidParams),
        );
      }
    });

    test('unknown agents and empty tasks', () {
      expect(
        () => f.cron.create(
          const CronDraft(agentId: 'nobody', prompt: 'x', schedule: hourly),
          by: Principal.owner,
        ),
        throwsA(isA<RuntimeRefusal>()),
      );
      expect(
        () => f.cron.create(
          const CronDraft(agentId: 'default', prompt: '  ', schedule: hourly),
          by: Principal.owner,
        ),
        refusedWith(RefusalReason.invalidParams),
      );
    });
  });

  test('the preview shows the next times', () {
    expect(f.cron.preview(const RunOnCron('0 9 1 * *')), [
      DateTime.utc(2027, 2, 1, 9),
      DateTime.utc(2027, 3, 1, 9),
      DateTime.utc(2027, 4, 1, 9),
    ]);
    expect(f.cron.preview(RunOnce(DateTime.utc(2027, 2))), hasLength(1));
  });
}

DeviceStatus _inZone(String zone) => DeviceStatus(
  deviceName: 'Test phone',
  model: 'Test',
  platform: 'linux',
  osVersion: '1',
  appVersion: '2.0.0',
  timeZone: zone,
  locale: 'en',
  batteryPercent: 80,
  isCharging: false,
);
