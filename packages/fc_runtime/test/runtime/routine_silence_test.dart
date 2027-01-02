import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

/// What a routine that has nothing to tell sends, whatever its model makes of
/// the sign for it.
void main() {
  late TestRuntime phone;
  late FakeChannels telegram;

  setUp(() async {
    phone = await TestRuntime.open(tearDown: addTearDown);
    phone.runtime.attachChannels(telegram = FakeChannels());
  });

  CronService cron() => phone.runtime.cron;

  Future<CronJob> create({String name = 'Page', bool isForApp = false}) =>
      cron().create(
        CronDraft(
          agentId: 'default',
          name: name,
          prompt: 'Tell me when the page changes.',
          schedule: const RunEvery(Duration(days: 1)),
          deliver: isForApp
              ? null
              : const DeliveryTarget(channel: 'telegram', chatId: '7'),
        ),
        by: Principal.owner,
      );

  var requests = 0;
  Future<CronRun> run(CronJob job, String answer) async {
    phone.model.says(answer);
    final started = await cron().trigger(
      job.id,
      requestId: 'r${requests++}',
      by: Principal.owner,
    );
    CronRun now() =>
        cron().runs(job.id).firstWhere((it) => it.id == started.id);
    await phone.until(() => now().status != 'running');
    await phone.until(
      () => phone.runtime.deliveries.open.every(
        (it) => it.status == DeliveryStatus.failed,
      ),
    );
    return now();
  }

  for (final answer in const [
    '[SILENT]',
    '[SILENT].',
    '`[SILENT]`',
    '**[SILENT]**',
    '[silent]',
    '[ SILENT ]',
    '[SLIENT]',
    '[SILENT',
    '[SILENT] Nothing new today.',
    '[SILENT]\n\nNo changes since yesterday.',
    'I looked at the page and nothing has changed.\n\n[SILENT]',
  ]) {
    test('silence is meant by ${answer.replaceAll('\n', ' / ')}', () async {
      expect((await run(await create(), answer)).status, 'silent');
      expect(telegram.sent, isEmpty);
    });
  }

  for (final answer in const [
    'Expected [SILENT] but found an error.',
    '[URGENT] The storm reaches the coast.',
    'Silent night is on at eight.',
  ]) {
    test('silence is not meant by $answer', () async {
      expect((await run(await create(), answer)).status, 'ok');
      expect(telegram.sent.single.text, answer);
    });
  }

  test('a report after the sign is sent without it', () async {
    final report = List.filled(30, 'Rain at noon.').join(' ');
    final result = await run(await create(), '[SILENT]\n\n$report');
    expect(result.status, 'ok');
    expect(telegram.sent.single.text, report);
  });

  test('a failure is told, whatever sign is beside it', () async {
    final result = await run(
      await create(isForApp: true),
      '[CRON_FAILURE] The page did not open.\n\n[SILENT]',
    );
    expect(result.status, 'error');
    expect(result.error, 'The page did not open.');
  });

  test('what was held back can be read, and nobody is notified', () async {
    final job = await create(isForApp: true);
    const answer = 'Nothing has changed.\n\n[SILENT]';
    final result = await run(job, answer);
    expect(result.summary, 'Nothing has changed.');
    expect(result.isUnread, isFalse);
    final session = phone.runtime.sessions.find(result.sessionId!)!;
    expect(session.isUnread, isFalse);
    expect(phone.host.notifier.visible, isEmpty);
    final chat = phone.runtime.sessions.messages(
      result.sessionId!,
      const MessageQuery(),
    );
    expect(chat.messages.last.text, answer);
  });

  test('the next run does not take it for told', () async {
    final job = await create();
    await run(job, 'The page is new.');
    await run(job, '[SILENT] Only the date has changed.');
    await run(job, '[SILENT]');
    final asked = phone.model.requests.last.messages.last.text;
    expect(asked, contains('The page is new.'));
    expect(asked, isNot(contains('Only the date')));
  });
}
