import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

import 'support/bench.dart';

void main() {
  test(
    'the code of a stranger is in no log, however the answer ends',
    () async {
      final lines = <String>[];
      Logger.root.level = Level.ALL;
      final logs = Logger.root.onRecord.listen(
        (record) => lines.add(
          '${record.message} ${record.object} ${record.error} '
          '${record.stackTrace}',
        ),
      );
      addTearDown(logs.cancel);
      final bench = await Bench.open();
      var tries = 0;
      bench.channel.onSend = (message, cancel) async => switch (++tries) {
        1 => throw StateError('Not sent: ${message.text}'),
        _ => const SendRefused('Not today'),
      };

      await bench.channel.receive('Let me in', from: 'eve');
      await bench.until(() => tries >= 1);
      await bench.channel.receive('Let me in', from: 'mallory');
      await bench.until(() => tries >= 2);
      final requests = bench.hub.requests;
      expect(requests, hasLength(2));
      for (final request in requests) {
        await bench.hub.decide(request.id, allow: request.senderId == 'eve');
      }
      await pumpEventQueue();

      expect(lines, isNotEmpty);
      for (final request in requests) {
        expect(lines.join('\n'), isNot(contains(request.code)));
      }
    },
  );
}
