import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'rest_routes.dart';

void main() {
  late Rest rest;
  late FakeChannels channels;

  const path = '/api/messaging/platforms';

  setUp(() async {
    rest = await Rest.open();
    channels = FakeChannels();
  });

  test('messengers are listed with their state', () async {
    expect((await rest.get(path))['platforms'], isEmpty);
    rest.phone.runtime.attachChannels(channels);

    final list = await rest.get(path);
    final row = list.objects('platforms').single;
    expect(row, containsPair('id', 'telegram'));
    expect(row, containsPair('state', 'connected'));
    expect((row['enabled'], row['configured']), (true, true));
    // Nothing to fill in: secrets are entered on the phone.
    expect(row['env_vars'], isEmpty);
    expect(await rest.get('$path/signature'), {'signature': list['signature']});
    channels.isOnline = false;
    final later = await rest.get('$path/signature');
    expect(later['signature'], isNot(list['signature']));
    expect(
      (await rest.get(path)).objects('platforms').single['state'],
      'retrying',
    );
  });

  test('one can be turned off, but not set up', () async {
    rest.phone.runtime.attachChannels(channels);
    final off = await rest.ok(
      'PUT',
      '$path/telegram',
      body: {'enabled': false, 'env': <String, Object?>{}},
    );
    expect(off['hot_served'], isTrue);
    expect(channels.isOnline, isFalse);

    Future<int> status(String id, JsonMap body) async =>
        (await rest.send('PUT', '$path/$id', body: body)).status;
    expect(await status('icq', {'enabled': true}), 404);
    expect(
      await status('telegram', {
        'env': {'TELEGRAM_BOT_TOKEN': 'x'},
      }),
      400,
    );
    rest.caller = Rest.guest;
    expect(await status('telegram', {'enabled': true}), 403);
    expect(channels.isOnline, isFalse);
  });
}
