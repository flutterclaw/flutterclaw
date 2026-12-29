import 'package:fc_channels/testing.dart';
import 'package:test/test.dart';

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
}
