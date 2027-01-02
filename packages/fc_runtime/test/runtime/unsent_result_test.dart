import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

/// What becomes of the result of a routine that its messenger does not take.
void main() {
  late TestRuntime phone;
  late FakeChannels telegram;
  late CronJob job;

  setUp(() async {
    phone = await TestRuntime.open(tearDown: addTearDown);
    phone.runtime.attachChannels(telegram = FakeChannels());
    job = await phone.runtime.cron.create(
      const CronDraft(
        agentId: 'default',
        name: 'News',
        prompt: 'Send me the news. Send the map to telegram:8 as well.',
        schedule: RunEvery(Duration(days: 1)),
        deliver: DeliveryTarget(channel: 'telegram', chatId: '7'),
      ),
      by: Principal.owner,
    );
  });

  CronService cron() => phone.runtime.cron;
  CronJob now() => cron().find(job.id)!;
  Iterable<HostNotice> notices() => phone.host.notifier.visible.values;
  void refuses() =>
      telegram.onSend = (_, _) async => const SendRefused('chat not found');

  /// Runs once and waits until every message of it has met its fate.
  Future<CronRun> run(String answer) async {
    phone.model.says(answer);
    final run = await cron().trigger(
      job.id,
      requestId: 'r${cron().runs(job.id).length}',
      by: Principal.owner,
    );
    CronRun it() => cron().runs(job.id).firstWhere((it) => it.id == run.id);
    await phone.until(() => it().endedAt != null);
    await phone.until(
      () => phone.runtime.deliveries.open.every(
        (it) =>
            it.status == DeliveryStatus.failed ||
            it.status == DeliveryStatus.unknown ||
            !telegram.isOnline,
      ),
    );
    return it();
  }

  test('has one notification that names the routine, however often', () async {
    refuses();
    for (var day = 0; day < 3; day++) {
      await run('The storm reaches the north coast tonight.');
    }
    final shown = notices().single;
    expect(shown.title, 'News');
    expect(shown.body, 'The result was not sent\ntelegram: chat not found');
    expect(shown.id, startsWith('cron-${job.id}'), reason: 'opens its page');
    expect(now().unreadCount, 3);
    expect(now().lastStatus, 'ok', reason: 'the work is done');

    telegram.onSend = (_, _) async => const SendSucceeded(['1']);
    await run('The storm is over.');
    expect(notices(), isEmpty);
    expect(cron().lastUnsentOf(now()), isNull);
  });

  test('is told apart from whatever else the run has sent', () async {
    await phone.runtime.tools.allowInRoutine(job.id, 'send_message');
    refuses();
    phone.model.calls('send_message', {'target': 'telegram:8', 'message': 'x'});
    final last = await run('[SILENT]');
    expect(phone.runtime.deliveries.open, hasLength(1));
    expect(cron().unsentOf(last), isNull);
    expect(cron().lastUnsentOf(now()), isNull);
    expect(now().unreadCount, 0);
    expect(cron().sendAgain(job.id), throwsA(isA<RuntimeRefusal>()));
  });

  test('is sent again without running the routine again', () async {
    refuses();
    final last = await run('The storm reaches the north coast tonight.');
    final unsent = cron().unsentOf(last)!;
    expect(unsent.hasFailed, isTrue);
    expect((unsent.channel, unsent.reason), ('telegram', 'chat not found'));

    telegram
      ..sent.clear()
      ..isOnline = false
      ..onSend = (_, _) async => const SendSucceeded(['1']);
    final requests = phone.model.requests.length;
    await cron().sendAgain(job.id);
    await cron().sendAgain(job.id);
    await phone.until(
      () => cron().lastUnsentOf(now())?.status == DeliveryStatus.pending,
    );
    expect(notices(), isEmpty);
    final heard = phone.events.whereType<CatalogChanged>().length;
    telegram.isOnline = true;
    await phone.until(() => cron().lastUnsentOf(now()) == null);
    expect(telegram.sent.map((message) => message.text), [
      'The storm reaches the north coast tonight.',
    ]);
    expect(phone.model.requests, hasLength(requests));
    expect(cron().runs(job.id), hasLength(1));
    expect(now().unreadCount, 0);
    expect(
      phone.events.whereType<CatalogChanged>().skip(heard),
      contains(
        isA<CatalogChanged>().having((it) => it.catalog, '', Catalog.cron),
      ),
    );
  });

  test('that waits for its messenger has not failed', () async {
    telegram.isOnline = false;
    final last = await run('The storm reaches the north coast tonight.');
    await phone.until(() => cron().unsentOf(last) != null);
    expect(cron().unsentOf(last)!.status, DeliveryStatus.pending);
    expect(notices(), isEmpty);
    expect(now().unreadCount, 0);
  });

  test('is not taken for refused when nobody knows', () async {
    telegram.onSend = (_, _) async => const SendUncertain('No answer.');
    final last = await run('The storm reaches the north coast tonight.');
    expect(cron().unsentOf(last)!.status, DeliveryStatus.unknown);
    expect(now().unreadCount, 0);
    expect(notices().single.body, startsWith('The result may not have'));
  });

  test('is known to the agent', () async {
    refuses();
    await run('The storm reaches the north coast tonight.');
    phone.model
      ..calls('cronjob_manage', {'action': 'list', 'job_id': job.id})
      ..calls('cronjob_manage', {'action': 'runs', 'job_id': job.id})
      ..says('It was not sent.');
    await phone.ask('Did the news come?');
    final results = [
      for (final message in phone.model.requests.last.messages)
        for (final part in message.parts.whereType<ToolResultPart>())
          part.parts.whereType<TextPart>().map((it) => it.text).join(),
    ];
    expect(results, hasLength(2));
    expect(results, everyElement(contains('the user has not got this result')));
    expect(results, everyElement(contains('chat not found')));
  });
}
