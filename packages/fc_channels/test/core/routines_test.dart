import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support/bench.dart';

/// Messages that a routine waits for.
void main() {
  late Bench bench;
  late CronJob job;

  setUp(() async {
    bench = await Bench.open(
      rules: {
        'groups': {
          'g': {'enabled': true},
        },
      },
    );
    job = await bench.phone.runtime.cron.create(
      const CronDraft(
        agentId: 'default',
        name: 'Doors',
        prompt: 'Look who it was',
        schedule: RunWhen(MessageCame(channel: 'telegram', text: 'doorbell')),
      ),
      by: Principal.owner,
    );
  });

  CronJob now() => bench.phone.runtime.cron.find(job.id)!;
  DateTime? changedAt() =>
      bench.phone.runtime.cron.triggers.stateOf(job.id).changedAt;

  test('one of the group plans its run, also when it is not for us', () async {
    await bench.channel.receive(
      'The DOORBELL rang',
      group: 'g',
      isForUs: false,
    );
    expect(changedAt(), isNotNull);
    expect(now().nextRunAt, isNotNull);
    expect(bench.phone.model.requests, isEmpty);
  });

  test('other words, commands and strangers do not', () async {
    await bench.channel.receive('Nothing', group: 'g', isForUs: false);
    await bench.channel.receive('/help doorbell');
    await bench.channel.receive('doorbell', from: 'eve');
    expect(changedAt(), isNull);
    expect(now().nextRunAt, isNull);
  });
}
