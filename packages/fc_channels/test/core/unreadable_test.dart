import 'package:fc_channels/src/adapter/channel_event.dart';
import 'package:fc_channels/testing.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'support/bench.dart';

/// Messages of a kind that a messenger has and the agent cannot read.
void main() {
  Future<void> send(
    Bench bench,
    String id, {
    String from = 'ana',
    String? group,
    DateTime? at,
  }) => bench.channel.deliver(
    MessageReceived(
      id: id,
      chat: FakeChannel.chat(from: from, group: group),
      sender: SenderRef(id: from),
      at: at ?? DateTime.now(),
      isUnreadable: true,
    ),
  );

  test('the sender hears it once a day, also after a crash', () async {
    final clock = ShiftedClock();
    final bench = await Bench.open(clock: clock);
    await send(bench, 'm1');
    await send(bench, 'm1');
    await send(bench, 'm2');
    await bench.sent(1);
    expect(bench.texts, [startsWith('I cannot read this kind of message.')]);

    await bench.crash();
    await send(bench, 'm3');
    await send(bench, 'm4', from: 'ben');
    await bench.sent(2);
    expect(bench.channel.sent.last.target.chatId, 'ben');

    clock.offset += const Duration(hours: 25);
    await send(bench, 'm5', at: clock.now());
    await bench.sent(3);
    expect(bench.phone.model.requests, isEmpty);
  });

  test('a group and somebody unknown hear nothing', () async {
    final bench = await Bench.open(
      rules: {
        'groups': {
          'team': {'enabled': true},
        },
      },
    );
    await send(bench, 'm1', group: 'team');
    await send(bench, 'm2', from: 'zoe');
    await bench.channel.receive('/status', from: 'ana');
    await bench.sent(1);
    expect(bench.texts.single, isNot(contains('cannot read')));
    expect(bench.hub.requests, isEmpty);
    expect(bench.phone.model.requests, isEmpty);
  });
}
