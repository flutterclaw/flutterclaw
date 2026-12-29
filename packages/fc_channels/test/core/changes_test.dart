import 'package:fc_channels/fc_channels.dart' show ChannelAccount;
import 'package:fc_channels/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../shared/changes.dart';
import 'support/bench.dart';

void main() {
  test(
    'an agent reacts, corrects and deletes in the chat it answers',
    () async {
      final bench = await Bench.open(
        rules: {
          'owners': ['ana'],
        },
      );
      final FakeChannel(:receive, :log) = bench.channel;
      bench.phone.model
        ..calls('send_message', {'action': 'react', 'reaction': '👍'})
        ..says('');
      await receive('Got it?', id: 'e1');
      await bench.until(() => bench.channel.changed.isNotEmpty);
      await bench.until(() => bench.phone.runtime.sessions.active.isEmpty);
      expect(log, contains('react ana e1: 👍'));
      expect(
        log.where((line) => line.contains('ask')),
        isEmpty,
        reason: 'no card in the chat it answers',
      );
    },
  );

  test('a message of another bot is not looked for in the new one', () async {
    final bench = await Bench.open();
    final before = DateTime.now().toUtc();
    Future<Object> delete(DateTime at) async => told(
      await bench.hub.send(
        OutgoingMessage(
          target: const DeliveryTarget(channel: 'telegram', chatId: 'ana'),
          text: '',
          change: MessageChange.delete(const ['7'], at: at),
        ),
      ),
    );
    expect(await delete(before), ['7']);

    bench.channel.account = const ChannelAccount(id: 'other', name: '@other');
    await bench.hub.configure('telegram', secrets: {'token': 'another'});
    await bench.until(() => bench.hub.canSend('telegram'));
    // Both bots call one of their messages to Ana 7.
    expect(await delete(before), startsWith('refused: The message is gone'));
    expect(bench.channel.changed, hasLength(1));
    expect(await delete(DateTime.now().toUtc()), ['7']);
  });
}
