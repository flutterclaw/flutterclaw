/// Strangers in a chat app, whom an administrator lets in from a client.
library;

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../openclaw_lab.dart';

void main() {
  late Lab lab;
  late FakeChannels channels;

  setUp(() async {
    lab = await Lab.open();
    lab.phone.runtime.attachChannels(channels = FakeChannels());
    channels.requests.add(
      SenderRequest(
        id: 'q1',
        channel: 'telegram',
        senderId: '4711',
        senderName: 'Ana',
        code: 'ABC234',
        preview: 'Hello, it is me',
        createdAt: DateTime.utc(2026, 12, 1, 8),
      ),
    );
  });

  JsonMap answer(String id) => {
    'channel': 'telegram',
    'accountId': 'default',
    'requestId': id,
  };

  test('an administrator sees who waits', () async {
    final wire = await lab.operator();
    final list = await wire.call('channels.pairing.list');
    const account = {
      'channel': 'telegram',
      'channelLabel': 'telegram',
      'accountId': 'default',
      'notifySupported': true,
    };
    expect(list, {
      'accounts': [account],
      'requests': [
        {
          'requestId': 'q1',
          ...account,
          'senderId': '4711',
          'senderLabel': 'Sender',
          'metadata': {'name': 'Ana', 'code': 'ABC234'},
          'createdAt': '2026-12-01T08:00:00.000Z',
          'lastSeenAt': '2026-12-01T08:00:00.000Z',
          'expiresAt': '2026-12-08T08:00:00.000Z',
        },
      ],
      'commandOwnerConfigured': true,
      'limits': {'pendingPerAccount': 3, 'ttlMs': 604800000},
    });
    final error = await wire.refusal('channels.pairing.list', {
      'channel': 'whatsapp',
    });
    expect(error['message'], 'unknown pairing channel: whatsapp');
  });

  test('who the owner is remains a question of the phone', () async {
    channels.requests
      ..clear()
      ..add(
        SenderRequest(
          id: 'q2',
          channel: 'telegram',
          senderId: '4712',
          code: 'ABC235',
          mayBeOwner: true,
          isAnswered: true,
          createdAt: DateTime.utc(2026, 12, 1, 8),
        ),
      );
    final wire = await lab.operator();
    final list = await wire.call('channels.pairing.list');
    expect(list['requests'], isEmpty);
    final error = await wire.refusal('channels.pairing.approve', answer('q2'));
    expect(error['message'], contains('no longer exists'));
    expect(channels.decisions, isEmpty);
  });

  test('and lets them in or turns them down, once', () async {
    final wire = await lab.operator();
    expect(await wire.call('channels.pairing.approve', answer('q1')), {
      'requestId': 'q1',
      'senderId': '4711',
      'notification': 'sent',
      'commandOwnerBootstrap': 'not-requested',
      'identityLink': 'not-requested',
    });
    expect(channels.decisions, {'q1': true});
    for (final method in const ['approve', 'dismiss']) {
      final error = await wire.refusal(
        'channels.pairing.$method',
        answer('q1'),
      );
      expect(error['message'], 'pending DM access request no longer exists');
    }
  });

  test('others neither see nor decide', () async {
    final wire = await lab.operator(
      scopes: const ['operator.read', 'operator.pairing'],
    );
    final list = await wire.call('channels.pairing.list');
    expect(list['requests'], isEmpty);
    for (final method in const ['approve', 'dismiss']) {
      final error = await wire.refusal(
        'channels.pairing.$method',
        answer('q1'),
      );
      expect(error['message'], 'missing scope: operator.admin');
    }
    expect(channels.decisions, isEmpty);
  });
}
