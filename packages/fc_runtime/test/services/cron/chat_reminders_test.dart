import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/services/cron/chat_reminders.dart';
import 'package:fc_runtime/src/store/state_db.dart';
import 'package:test/test.dart';

import '../support/fixture.dart';

const DeliveryTarget _chat = DeliveryTarget(channel: 'telegram', chatId: '7');

/// Monday 2027-01-04, 09:00 UTC. No messenger is attached, so what is handed to
/// the ledger stays there to be looked at.
void main() {
  late Fixture f;
  setUp(() {
    f = Fixture.create();
    f.cron.start();
  });

  ChatReminder reminder({
    String id = 'reminder:1',
    Duration within = const Duration(minutes: 1),
    CronSchedule? schedule,
    String title = 'Laundry',
    String body = '',
    String agentId = 'default',
  }) {
    final at = f.clock.now().add(within);
    return ChatReminder(
      id: id,
      agentId: agentId,
      sessionId: 's1',
      target: _chat,
      title: title,
      body: body,
      schedule: schedule ?? RunOnce(at),
      nextAt: at,
      createdAt: f.clock.now(),
    );
  }

  /// Lets [time] pass and wakes the process, as the timer or the OS would.
  Future<void> pass(Duration time) async {
    f.clock.advance(time);
    f.host.wakes.wake();
    await f.settle();
  }

  List<Delivery> handedOver() => f.kernel.store.deliveries.open;
  List<String> texts() => [for (final it in handedOver()) it.message.text];

  test('comes at its time, to the chat it was asked for in, once', () async {
    f.cron.remind(reminder(body: 'It rains at five.'));
    await f.settle();
    expect(f.host.wakes.at, DateTime.utc(2027, 1, 4, 9, 1));
    await pass(const Duration(seconds: 59));
    expect(handedOver(), isEmpty);
    await pass(const Duration(seconds: 1));
    final sent = handedOver().single;
    expect(sent.message.text, 'Reminder: Laundry\n\nIt rains at five.');
    expect(sent.message.target.chatId, '7');
    expect(sent.message.isApproved, isTrue);
    expect(sent.sessionId, 's1');
    expect(f.cron.reminders(), isEmpty);
    expect(f.host.wakes.at, isNull);
    await pass(const Duration(days: 1));
    expect(handedOver(), hasLength(1));
    expect(f.prompts.submitted, isEmpty, reason: 'no model is asked');
  });

  test(
    'is kept over the end of the process and says that it is late',
    () async {
      f.cron.remind(reminder());
      await f.restart();
      f.clock.advance(const Duration(hours: 2));
      f.cron.start();
      await f.settle();
      expect(texts().single, startsWith('Reminder: Laundry\n\nIt was for '));
      expect(f.cron.reminders(), isEmpty);
      // What was handed over is the matter of the ledger, also after a crash.
      await f.restart();
      f.cron.start();
      await f.settle();
      expect(handedOver(), hasLength(1));
    },
  );

  test('a full phone loses none and repeats none', () async {
    f.cron.remind(reminder());
    f.kernel.store.execute(
      'CREATE TEMP TRIGGER full BEFORE INSERT ON deliveries '
      "BEGIN SELECT RAISE(ABORT, 'database or disk is full'); END",
    );
    await pass(const Duration(minutes: 1));
    expect(f.cron.reminders(), hasLength(1));
    f.kernel.store.execute('DROP TRIGGER full');
    await pass(const Duration(minutes: 1));
    expect(texts(), ['Reminder: Laundry']);
    expect(f.cron.reminders(), isEmpty);
  });

  test('one that repeats goes on, also where a time was missed', () async {
    f.cron.remind(
      reminder(
        schedule: const RunOnCron('0 10 * * *'),
        within: const Duration(hours: 1),
      ),
    );
    await pass(const Duration(hours: 1));
    expect(handedOver(), hasLength(1));
    expect(f.cron.reminders().single.nextAt, DateTime.utc(2027, 1, 5, 10));
    // Three days without power are one message and not three.
    await pass(const Duration(days: 3));
    expect(handedOver(), hasLength(2));
    expect(f.cron.reminders().single.nextAt, DateTime.utc(2027, 1, 8, 10));
  });

  test('one that repeats follows the phone to another zone', () async {
    f.cron.remind(
      reminder(
        schedule: const RunOnCron('0 10 * * *'),
        within: const Duration(hours: 1),
      ),
    );
    final once = reminder(id: 'reminder:2', within: const Duration(hours: 5));
    f.cron.remind(once);
    f.host.status = const DeviceStatus(timeZone: 'America/New_York');
    await f.settle();
    expect(f.cron.reminders().map((it) => it.nextAt), [
      once.nextAt,
      DateTime.utc(2027, 1, 4, 15),
    ]);
  });

  test('what was due in a backup does not come again', () async {
    f.cron.remind(reminder());
    f.cron.remind(
      reminder(
        id: 'reminder:2',
        schedule: const RunOnCron('0 10 * * *'),
        within: const Duration(hours: 1),
      ),
    );
    f.kernel.store.meta.write(StateDb.copyMark, '1');
    await f.restart();
    f.clock.advance(const Duration(hours: 2));
    f.cron.start();
    await f.settle();
    expect(handedOver(), isEmpty);
    expect(f.cron.reminders().single.nextAt, DateTime.utc(2027, 1, 5, 10));
  });

  test('comes although routines are switched off or wait', () async {
    await f.config.patch({
      'cron': {'enabled': false},
    });
    f.cron.remind(reminder());
    await f.settle();
    expect(f.host.wakes.at, DateTime.utc(2027, 1, 4, 9, 1));
    await pass(const Duration(minutes: 1));
    expect(handedOver(), hasLength(1));
  });

  test('is woken for whichever is first, a routine or a reminder', () async {
    await f.cron.create(
      const CronDraft(
        agentId: 'default',
        prompt: 'Say what is new',
        schedule: RunOnCron('30 9 * * *'),
      ),
      by: Principal.owner,
    );
    await f.settle();
    expect(f.host.wakes.at, DateTime.utc(2027, 1, 4, 9, 30));
    f.cron.remind(reminder(within: const Duration(minutes: 5)));
    await f.settle();
    expect(f.host.wakes.at, DateTime.utc(2027, 1, 4, 9, 5));
    expect(f.cron.forgetReminder('reminder:1'), isTrue);
    expect(f.cron.forgetReminder('reminder:1'), isFalse);
    await f.settle();
    expect(f.host.wakes.at, DateTime.utc(2027, 1, 4, 9, 30));
    expect(f.cron.jobs(), hasLength(1), reason: 'reminders are no routines');
  });

  test('there is a limit, and an agent takes its own with it', () async {
    await f.agents.create(const AgentDraft(name: 'Ben', id: 'ben'));
    f.cron.remind(reminder(id: 'of ben', agentId: 'ben'));
    for (var i = 1; i < ChatReminders.most; i++) {
      f.cron.remind(reminder(id: 'reminder:$i'));
    }
    expect(
      () => f.cron.remind(reminder(id: 'too many')),
      refusedWith(RefusalReason.invalidParams),
    );
    await f.agents.delete('ben');
    expect(f.cron.reminders(agentId: 'ben'), isEmpty);
    expect(f.cron.reminders(), hasLength(ChatReminders.most - 1));
  });
}
