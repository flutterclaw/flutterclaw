import 'package:fc_channels/src/adapter/service_client.dart';
import 'package:fc_channels/src/core/local_channel_hub.dart';
import 'package:fc_channels/src/signal/signal_channel.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../telegram/fake_telegram.dart' show until;
import 'fake_signal.dart';

void main() {
  test('the owner talks to the agent through a note to self', () async {
    final server = await FakeSignal.start();
    addTearDown(server.close);
    final phone = await TestRuntime.open(tearDown: addTearDown);
    phone.model.says('It is **done**.');
    final http = ServiceClient();
    addTearDown(http.close);
    final hub = LocalChannelHub(
      phone.runtime,
      kinds: const [SignalChannel()],
      http: http,
      partsWindow: const Duration(milliseconds: 5),
    );
    addTearDown(hub.close);
    phone.runtime.attachChannels(hub);
    await hub.start();
    await hub.configure(
      'signal',
      settings: {
        'url': server.url,
        'number': ownNumber,
        'owners': [ownNumber],
      },
    );
    await until(() => server.of('/v1/receive').isNotEmpty);

    // Signal keeps the time of the sender, so it has to be now.
    final now = DateTime.now().millisecondsSinceEpoch;
    server.push(sentElsewhere('Do it', timestamp: now));
    await phone.until(() => server.of('/v2/send').isNotEmpty);

    final sent = server.of('/v2/send').single.json;
    expect(sent['recipients'], [ownUuid]);
    expect(sent['message'], 'It is **done**.');
    expect(hub.requests, isEmpty, reason: 'the owner is not asked about');
  });
}
