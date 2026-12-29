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
}
