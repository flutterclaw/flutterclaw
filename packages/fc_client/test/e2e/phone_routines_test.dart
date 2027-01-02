/// Routines of the phone as its own app shows and changes them.
library;

import 'package:fc_client/src/api/routines.dart';
import 'package:fc_runtime/fc_runtime.dart' as phone;
import 'package:test/test.dart';

import 'support/phone_rig.dart';

void main() {
  test('a routine in the time of another city stays there', () async {
    final rig = await PhoneRig.open();
    final cron = rig.phone.runtime.cron;
    final job = await cron.create(
      const phone.CronDraft(
        agentId: 'default',
        name: 'Wall Street',
        prompt: 'How did the market of New York open?',
        schedule: phone.RunOnCron('35 9 * * 1-5', timeZone: 'America/New_York'),
      ),
      by: phone.Principal.owner,
    );
    final book = rig.machine.routines;
    final subscription = book.all.changes.listen((_) {});
    addTearDown(subscription.cancel);
    await book.refresh();

    Future<void> move(String expression, String? timeZone) => book.save(
      book.all.value.single,
      RoutineDraft(
        agentId: 'default',
        name: 'Wall Street',
        prompt: 'How did the market of New York open?',
        timing: RunByCron(expression, timeZone: timeZone),
      ),
    );

    final shown = book.all.value.single.timing as RunByCron;
    expect(shown.timeZone, 'America/New_York');
    await move('5 10 * * 1-5', shown.timeZone);
    expect(cron.find(job.id)!.schedule.toJson(), {
      'kind': 'cron',
      'expr': '5 10 * * 1-5',
      'tz': 'America/New_York',
    });
    await book.refresh();
    await move('5 10 * * 1-5', null);
    expect(cron.find(job.id)!.schedule.toJson(), {
      'kind': 'cron',
      'expr': '5 10 * * 1-5',
    });
  });
}
