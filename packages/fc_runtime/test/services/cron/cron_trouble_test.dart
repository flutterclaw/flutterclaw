import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/services/cron/cron_outcome.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../support/fixture.dart';

const _hourly = RunEvery(Duration(hours: 1));
const _outOfReach = 'The AI provider is overloaded';

/// What becomes of a routine while its runs fail, and what the user hears of it.
void main() {
  late Fixture f;
  late FakeChannels channels;

  setUp(() async {
    f = Fixture.create();
    f.kernel.channels = channels = FakeChannels();
    await f.config.patch({
      'channels': {
        'telegram': {
          'owners': ['7'],
        },
      },
    });
    f.deliveries.start();
    f.cron.start();
  });

  Future<CronJob> create(
    CronSchedule schedule, {
    String? chat,
    List<String>? toolsets,
  }) => f.cron.create(
    CronDraft(
      agentId: 'default',
      name: 'Report',
      prompt: 'Say what is new',
      schedule: schedule,
      toolsets: toolsets,
      deliver: chat == null
          ? null
          : DeliveryTarget(channel: 'telegram', chatId: chat),
    ),
    by: Principal.owner,
  );

  CronJob reload(CronJob job) => f.cron.find(job.id)!;
  Iterable<String> sent() => channels.sent.map((message) => message.text);

  /// Goes to the next start of [job]. False when there is none.
  Future<bool> goOn(CronJob job) async {
    final next = reload(job).nextRunAt;
    if (next == null) return false;
    f.clock.jumpTo(next);
    f.host.wakes.wake();
    await f.settle();
    return true;
  }

  Future<void> fail({
    LlmFailure failure = LlmFailure.overloaded,
    Duration? retryAfter,
    int answers = 0,
  }) async {
    f.prompts.finish(
      f.prompts.submitted.last.submissionId,
      text: '',
      status: TurnStatus.error,
      failure: failure,
      retryAfter: retryAfter,
      usage: LlmUsage(calls: answers),
    );
    await f.settle();
  }

  Future<void> answer(String text) async {
    f.prompts.finish(f.prompts.submitted.last.submissionId, text: text);
    await f.settle();
  }

  for (final failure in [
    LlmFailure.overloaded,
    LlmFailure.serverError,
    LlmFailure.timeout,
    LlmFailure.rateLimit,
    LlmFailure.upstreamRateLimit,
  ]) {
    test('a provider that is out for a day (${failure.name}) pauses no routine '
        'and is told once', () async {
      final job = await create(_hourly, chat: '7');
      final end = f.clock.now().add(const Duration(days: 1));
      while (f.clock.now().isBefore(end)) {
        expect(await goOn(job), isTrue);
        await fail(failure: failure);
        expect(reload(job).state, CronJobState.active);
      }
      expect(sent(), hasLength(1));
      expect(sent().single, endsWith('The routine goes on by itself.'));
      expect(f.host.notifier.history, hasLength(1));

      await goOn(job);
      await answer('News');
      // The next outage is another one.
      for (var i = 0; i < 4; i++) {
        await goOn(job);
        await fail(failure: failure);
      }
      expect(sent(), hasLength(2));
    });
  }

  test('another try of the same work is no failure of its own', () async {
    final job = await create(_hourly);
    for (var hour = 1; hour <= maxCronFailures; hour++) {
      // The regular run and three tries, in which a model has answered.
      for (var i = 0; i < 4; i++) {
        expect(reload(job).state, CronJobState.active, reason: '$hour, $i');
        await goOn(job);
        await fail(failure: LlmFailure.incompleteResponse, answers: 1);
      }
    }
    expect(reload(job).state, CronJobState.paused);
  });

  test('a used up quota is left alone until it is there again', () async {
    final job = await create(_hourly, chat: '7');
    await goOn(job);
    final back = f.clock.now().add(const Duration(hours: 10, minutes: 20));
    await fail(
      failure: LlmFailure.rateLimit,
      retryAfter: const Duration(hours: 10, minutes: 20),
    );
    expect(reload(job).nextRunAt, back);
    expect(sent().single, contains('The limit of the AI provider'));

    // Waking up in between changes nothing.
    f.clock.advance(const Duration(hours: 3));
    f.host.wakes.wake();
    await f.settle();
    expect(reload(job).nextRunAt, back);
    expect(f.prompts.submitted, hasLength(1));

    await goOn(job);
    expect(f.prompts.submitted, hasLength(2));
    await answer('News');
    expect(reload(job).nextRunAt, DateTime.utc(2027, 1, 4, 21));
  });

  test('a clock that was ahead holds nobody back', () async {
    final job = await create(_hourly);
    await goOn(job);
    await fail(
      failure: LlmFailure.rateLimit,
      retryAfter: const Duration(hours: 5),
    );
    f.clock.jumpTo(DateTime.utc(2027, 1, 2, 9));
    f.host.wakes.wake();
    await f.settle();
    expect(reload(job).nextRunAt, DateTime.utc(2027, 1, 2, 10));
  });

  test('no provider holds a routine for longer than a day', () async {
    final job = await create(_hourly);
    await goOn(job);
    await fail(
      failure: LlmFailure.rateLimit,
      retryAfter: const Duration(days: 20),
    );
    expect(reload(job).nextRunAt, f.clock.now().add(maxCronHold));
  });

  test('a limit of the month does not pause a routine', () async {
    final job = await create(const RunEvery(Duration(days: 1)), chat: '7');
    for (var day = 0; day <= maxCronFailures + 1; day++) {
      expect(await goOn(job), isTrue, reason: '$day');
      await fail(
        failure: LlmFailure.billing,
        retryAfter: Duration(days: 20 - day),
      );
      expect(reload(job).state, CronJobState.active, reason: '$day');
    }
    expect(sent(), hasLength(1));
  });

  test('a short limit is waited for instead of asking too early', () async {
    final job = await create(const RunEvery(Duration(days: 1)), chat: '7');
    await goOn(job);
    await fail(
      failure: LlmFailure.rateLimit,
      retryAfter: const Duration(minutes: 20),
    );
    expect(
      reload(job).nextRunAt,
      f.clock.now().add(const Duration(minutes: 20)),
    );
    expect(sent(), isEmpty);
    expect(f.host.notifier.history, isEmpty);
  });

  test('the only date of a routine is tried for a day', () async {
    final at = DateTime.utc(2027, 1, 4, 10);
    final job = await create(RunOnce(at), chat: '7');
    while (await goOn(job)) {
      await fail();
      expect(f.prompts.submitted.length, lessThan(40));
    }
    expect(
      f.clock.now().difference(at),
      greaterThan(const Duration(hours: 23)),
    );
    expect(reload(job).state, CronJobState.paused);
    expect(sent(), hasLength(2));
    expect(sent().last, contains('has no other date'));
  });

  test('what happened is not lost because a provider is out', () async {
    final after = await create(_hourly);
    final job = await create(RunWhen(RoutineEnded(after.id)));
    await goOn(after);
    await answer('Rain at noon');
    for (var i = 0; i < 8; i++) {
      await goOn(job);
      // The other routine may have started as well.
      final own = f.cron.runs(job.id).first;
      f.prompts.finish(
        own.id,
        text: '',
        status: TurnStatus.error,
        failure: LlmFailure.overloaded,
      );
      await f.settle();
    }
    await goOn(job);
    final own = f.cron.runs(job.id).first;
    final prompt = f.prompts.submitted.singleWhere(
      (prompt) => prompt.submissionId == own.id,
    );
    expect(prompt.context, contains('Rain at noon'));
  });

  group('a failure is told', () {
    test('in the chat that waits for the answer, and in the app', () async {
      final job = await create(_hourly, chat: '7');
      await goOn(job);
      await fail(failure: LlmFailure.auth);
      expect(sent().single, startsWith('Report: The AI provider does not'));
      expect(f.host.notifier.visible.values.single.kind, NoticeKind.failure);

      // The same again is no news for the chat, and another reason is.
      await goOn(job);
      await fail(failure: LlmFailure.auth);
      expect(sent(), hasLength(1));
      expect(f.host.notifier.history, hasLength(2));
      await goOn(job);
      await fail(failure: LlmFailure.billing);
      expect(sent(), hasLength(2));
    });

    test('not while it is tried again, and when that was no use', () async {
      final job = await create(const RunEvery(Duration(days: 1)), chat: '7');
      for (var i = 0; i < 3; i++) {
        await goOn(job);
        await fail();
        expect(sent(), isEmpty);
        expect(f.host.notifier.history, isEmpty);
      }
      await goOn(job);
      await fail();
      expect(sent().single, startsWith('Report: $_outOfReach'));
      expect(f.host.notifier.history, hasLength(1));
    });

    test('once when it pauses the routine', () async {
      final job = await create(_hourly, chat: '7');
      for (var i = 0; i < maxCronFailures; i++) {
        await goOn(job);
        await answer('[CRON_FAILURE] The site is down.');
      }
      expect(reload(job).state, CronJobState.paused);
      expect(sent(), [
        'Report: The site is down.',
        'Report: Paused, because it failed 5 times in a row. The site is down.',
      ]);
    });

    test('without the reason to other people', () async {
      final job = await create(_hourly, chat: '8');
      await goOn(job);
      await fail(failure: LlmFailure.auth);
      // The name often is the beginning of the task.
      expect(
        sent().single,
        'A message that was planned for this chat did not come this time.',
      );
      expect(
        f.host.notifier.visible.values.single.body,
        contains('does not accept the sign-in'),
      );
    });

    test('without the name to other people when it is paused', () async {
      final job = await create(
        RunOnce(DateTime.utc(2027, 1, 4, 10)),
        chat: '8',
      );
      await goOn(job);
      await fail(failure: LlmFailure.auth);
      expect(reload(job).state, CronJobState.paused);
      expect(
        sent().single,
        'What was planned for this chat does not work and is paused.',
      );
    });

    test('also when the process ended before it was noted', () async {
      final job = await create(_hourly, chat: '7');
      await goOn(job);
      final run = f.cron.runs(job.id).first;
      final store = f.kernel.store;
      final claimed = store.admissions.claimNext(
        run.sessionId!,
        epoch: 1,
        turnId: 't',
        now: f.clock.now(),
      )!;
      store.admissions.settle(
        claimed.admission.id,
        AdmissionOutcome.failed,
        now: f.clock.now(),
      );
      await f.restart();
      f.kernel.channels = channels;
      f.deliveries.start();
      f.cron.start();
      await f.settle();
      expect(f.cron.runs(job.id).first.status, 'error');
      // It is tried again first.
      expect(sent(), isEmpty);
      expect(
        reload(job).nextRunAt,
        f.clock.now().add(const Duration(minutes: 1)),
      );
    });
  });

  test('what the user has done by hand is not tried again', () async {
    final job = await create(const RunEvery(Duration(days: 1)));
    await goOn(job);
    await fail();
    expect(reload(job).nextRunAt, isNot(DateTime.utc(2027, 1, 6, 9)));
    await f.cron.trigger(job.id, requestId: '1', by: Principal.owner);
    await f.settle();
    await answer('News');
    expect(reload(job).nextRunAt, DateTime.utc(2027, 1, 6, 9));
  });

  test('not even when it has no other date', () async {
    final job = await create(RunOnce(DateTime.utc(2027, 1, 4, 10)), chat: '7');
    await goOn(job);
    await fail();
    expect(reload(job).nextRunAt, isNotNull);
    await f.cron.trigger(job.id, requestId: '1', by: Principal.owner);
    await f.settle();
    await answer('Done by hand');
    expect(reload(job).state, CronJobState.completed);
    expect(await goOn(job), isFalse);
    expect(f.prompts.submitted, hasLength(2));
  });

  test('but it is when it got another task meanwhile', () async {
    final job = await create(RunOnce(DateTime.utc(2027, 1, 4, 10)), chat: '7');
    await goOn(job);
    await fail();
    final next = reload(job).nextRunAt;
    await f.cron.trigger(job.id, requestId: '1', by: Principal.owner);
    await f.settle();
    await f.cron.save(reload(job).copyWith(prompt: 'Write to Ben as well'));
    await answer('Done by hand');
    expect(reload(job).state, CronJobState.active);
    expect(reload(job).nextRunAt, next);
    expect(await goOn(job), isTrue);
  });

  test('but it is when doing it by hand failed as well', () async {
    final job = await create(RunOnce(DateTime.utc(2027, 1, 4, 10)));
    await goOn(job);
    await fail();
    final next = reload(job).nextRunAt;
    await f.cron.trigger(job.id, requestId: '1', by: Principal.owner);
    await f.settle();
    await fail();
    expect(reload(job).state, CronJobState.active);
    expect(reload(job).nextRunAt, next);
  });
}
