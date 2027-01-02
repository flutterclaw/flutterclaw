import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/auth/client_record.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'rest_routes.dart';

void main() {
  late Rest rest;
  late FakeChannels messenger;

  setUp(() async {
    rest = await Rest.open();
    rest.phone.runtime.attachChannels(messenger = FakeChannels());
  });

  /// A private chat of somebody on Telegram.
  Future<void> writes(String id) => rest.phone.runtime.sessions.create(
    NewSession(
      requestId: 'telegram:$id',
      key: 'agent:default:telegram:direct:$id',
      source: 'telegram',
      chatId: id,
      chatType: 'direct',
    ),
    by: Caller.app.principal,
  );

  Future<List<JsonMap>> targets() async =>
      (await rest.get('/api/cron/delivery-targets')).objects('targets');

  Future<JsonMap> make(String deliver) => rest.ok(
    'POST',
    '/api/cron/jobs',
    body: {'prompt': 'x', 'schedule': '2h', 'deliver': deliver},
  );

  test('a messenger alone means the chat of the owner', () async {
    await rest.phone.runtime.config.patch({
      'channels': {
        'telegram': {
          'owners': ['7'],
        },
      },
    });
    await writes('8');
    expect(
      (await targets()).map((row) => (row['id'], row['home_target_set'])),
      [('local', true), ('telegram', false)],
    );
    final refused = await rest.send(
      'POST',
      '/api/cron/jobs',
      body: {'prompt': 'x', 'schedule': '2h', 'deliver': 'telegram'},
    );
    expect(refused.status, 400);
    expect(Rest.text(refused), contains('Write to it there first'));

    await writes('7');
    expect((await targets()).last['home_target_set'], isTrue);
    final job = await make('telegram');
    expect(job['deliver'], 'telegram');
    final saved = rest.phone.runtime.cron.jobs().single;
    expect(saved.deliver?.chatId, '7');
    expect(saved.deliver?.threadId, isNull);
  });

  test('also when the owner writes there under another id', () async {
    await rest.phone.runtime.config.patch({
      'channels': {
        'telegram': {
          'owners': ['+34611111111'],
        },
      },
    });
    await writes('7');
    expect((await targets()).last['home_target_set'], isFalse);
    messenger.onIdsOf = (_) => {'+34611111111', '7'};
    expect((await targets()).last['home_target_set'], isTrue);
    expect((await make('telegram'))['deliver'], 'telegram');
    expect(rest.phone.runtime.cron.jobs().single.deliver?.chatId, '7');
  });

  test('an address and the phone itself still work', () async {
    expect((await make('telegram:8'))['deliver'], 'telegram:8');
    expect((await make('telegram:8:3'))['deliver'], 'telegram:8:3');
    expect((await make('local'))['deliver'], 'local');
    expect((await make('origin'))['deliver'], 'local');
    for (final wrong in ['telegram,local', 'pigeon', 'pigeon:1', 'telegram:']) {
      final reply = await rest.send(
        'POST',
        '/api/cron/jobs',
        body: {'prompt': 'x', 'schedule': '2h', 'deliver': wrong},
      );
      expect(reply.status, 400, reason: wrong);
    }
  });

  group('a result that its messenger refused', () {
    late CronJob job;

    setUp(() async {
      job = await rest.phone.runtime.cron.create(
        const CronDraft(
          agentId: 'default',
          name: 'News',
          prompt: 'Send me the news.',
          schedule: RunEvery(Duration(days: 1)),
          deliver: DeliveryTarget(channel: 'telegram', chatId: '7'),
        ),
        by: Principal.owner,
      );
    });

    Future<void> run(SendOutcome outcome, {int times = 1}) async {
      final Rest(:phone) = rest;
      messenger.onSend = (_, _) async => outcome;
      for (var day = 0; day < times; day++) {
        final before = messenger.sent.length;
        phone.model.says('The storm reaches the north coast tonight.');
        await phone.runtime.cron.trigger(
          job.id,
          requestId: 'r$before',
          by: Principal.owner,
        );
        await phone.until(
          () =>
              messenger.sent.length > before &&
              !phone.runtime.cron.runs(job.id).any((it) => it.endedAt == null),
        );
        await phone.until(
          () => phone.runtime.deliveries.open.every(
            (it) =>
                it.status == DeliveryStatus.failed ||
                it.status == DeliveryStatus.unknown,
          ),
        );
      }
    }

    test('is a status of its own, with the reason', () async {
      await run(const SendRefused('chat not found'));
      final now = await rest.get('/api/cron/jobs/${job.id}');
      expect(now['last_status'], 'delivery_failed');
      expect(now['last_error'], isNull);
      expect(now['last_delivery_error'], 'chat not found');
      expect(now['last_delivery_unverified'], isNull);
      expect(now['unread_count'], 1);
      expect(now.object('latest_execution')!['status'], 'completed');
      expect(now.object('latest_execution')!['delivery_outcome'], 'failed');
      final runs = await rest.get('/api/cron/jobs/${job.id}/runs');
      expect(runs.objects('runs').single['execution_outcome'], {
        'status': 'completed',
        'delivery_outcome': 'failed',
      });
    });

    test('is good again once it has arrived', () async {
      await run(const SendRefused('chat not found'));
      messenger.onSend = (_, _) async => const SendSucceeded(['1']);
      await rest.phone.runtime.cron.sendAgain(job.id);
      await rest.phone.until(() => rest.phone.runtime.deliveries.open.isEmpty);
      final now = await rest.get('/api/cron/jobs/${job.id}');
      expect(now['last_status'], 'ok');
      expect(now['last_delivery_error'], isNull);
      expect(now['unread_count'], 0);
    });

    test('is not called refused when nobody knows', () async {
      await run(const SendUncertain('The messenger did not answer.'));
      final now = await rest.get('/api/cron/jobs/${job.id}');
      expect(now['last_status'], 'ok');
      expect(now['last_delivery_error'], isNull);
      expect(now['last_delivery_unverified'], ['telegram:7']);
      expect(now['unread_count'], 0);
    });
  });
}
