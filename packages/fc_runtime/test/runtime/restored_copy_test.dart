import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

/// A backup is made while the agents work, and is brought back days later, on
/// this phone or on another one. What was under way when it was made has gone on
/// where it was made, and must not happen a second time.
void main() {
  late ManualClock clock;
  late TestRuntime phone;

  setUp(() async {
    clock = ManualClock(DateTime.utc(2026, 3, 4, 8));
    phone = await TestRuntime.open(tearDown: addTearDown, clock: clock);
  });

  Future<void> bringBackLater(Duration later) async {
    final copy = '${phone.directory.path}/copy.db';
    await phone.runtime.data.copyTo(copy);
    await phone.runtime.close(grace: Duration.zero);
    for (final suffix in const ['', '-wal', '-shm']) {
      final file = File('${phone.home}/state.db$suffix');
      if (file.existsSync()) file.deleteSync();
    }
    File(copy).renameSync('${phone.home}/state.db');
    clock.advance(later);
    await phone.restart();
    await pumpEventQueue();
  }

  test('neither a turn nor what waits behind it is done again', () async {
    phone.model.hangs();
    await phone.submit('Order the pizza');
    await phone.until(() => phone.model.requests.length == 1);
    final waiting = await phone.submit('Order the ice cream');
    await bringBackLater(const Duration(minutes: 10));

    expect(phone.model.requests, hasLength(1));
    expect(phone.transcript(), [
      'user: Order the pizza',
      'failed_turn: The app was closed before the answer was complete.',
    ]);
    final session = phone.runtime.sessions.snapshot(phone.sessionId);
    expect(session.pending.map((prompt) => prompt.id), [waiting.id]);
    expect(session.queueHeld, isTrue, reason: 'the user decides');

    phone.model.says('It is on its way.');
    await phone.runtime.prompts.resumeQueue(phone.sessionId);
    await phone.next<TurnCompleted>();
    expect(phone.transcript().last, 'assistant: It is on its way.');

    // Only once: from now on this is where the agents work.
    phone.model.hangs();
    await phone.submit('And a cake');
    await phone.until(() => phone.model.requests.length == 3);
    phone.model.says('Done.');
    await phone.crash();
    await phone.next<TurnCompleted>();
    expect(phone.transcript().last, 'assistant: Done.');
  });

  test('nobody in a messenger gets an answer from the past', () async {
    final chat = await phone.runtime.sessions.create(
      const NewSession(
        requestId: 'ben',
        source: 'telegram',
        key: 'agent:default:telegram:direct:7',
        chatId: '7',
        chatType: 'direct',
      ),
      by: Principal.owner,
    );
    phone.model.hangs();
    await phone.submit('Are you there?', sessionId: chat.id);
    await phone.until(() => phone.model.requests.length == 1);
    await phone.submit('Hello?', sessionId: chat.id);
    final reply = await phone.runtime.deliveries.enqueue(
      const OutgoingMessage(
        target: DeliveryTarget(channel: 'telegram', chatId: '7'),
        text: 'The door code is 1234',
      ),
    );
    await bringBackLater(const Duration(minutes: 10));

    expect(phone.runtime.sessions.snapshot(chat.id).pending, isEmpty);
    expect(phone.model.requests, hasLength(1));
    final open = phone.runtime.deliveries.open.single;
    expect((open.id, open.status), (reply.id, DeliveryStatus.unknown));
  });

  test('a routine goes on with its next time', () async {
    final cron = phone.runtime.cron;
    final once = await cron.create(
      CronDraft(
        agentId: 'default',
        name: 'Birthday',
        prompt: 'Wish Ben a happy birthday',
        schedule: RunOnce(clock.now().add(const Duration(hours: 1))),
      ),
      by: Principal.owner,
    );
    final daily = await cron.create(
      const CronDraft(
        agentId: 'default',
        name: 'Report',
        prompt: 'Send the report',
        schedule: RunOnCron('0 9 * * *', timeZone: 'UTC'),
      ),
      by: Principal.owner,
    );
    await bringBackLater(const Duration(days: 2));

    expect(phone.model.requests, isEmpty);
    final jobs = phone.runtime.cron;
    expect(jobs.find(daily.id)!.nextRunAt, DateTime.utc(2026, 3, 6, 9));
    expect(jobs.runs(daily.id).single.status, 'missed');
    final birthday = jobs.find(once.id)!;
    expect(birthday.state, CronJobState.paused);
    expect(birthday.lastError, contains('may have run already'));
  });
}
