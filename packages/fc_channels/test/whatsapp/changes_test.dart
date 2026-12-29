import 'package:fc_channels/src/adapter/channel_event.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../shared/changes.dart';
import 'support.dart';

void main() {
  final now = DateTime.now();

  Future<Object> change(
    Connected whatsApp,
    MessageChange change, {
    String to = anaId,
    String text = '',
    bool isApproved = false,
  }) async => told(
    await changeIn(
      whatsApp.adapter,
      target(to),
      change,
      text: text,
      isApproved: isApproved,
    ),
  );

  group('With a number of the agent', () {
    late Connected whatsApp;

    setUp(() async => whatsApp = await Connected.open({'mode': 'number'}));

    test('reacts to a message, corrects and deletes', () async {
      await whatsApp.client.receive('Hi', from: anaNumber, id: 'A1');
      final id = (whatsApp.link.events.single as MessageReceived).messageId!;
      whatsApp.client.log.clear();
      expect(await change(whatsApp, MessageChange.react(id, '👍')), ['👍']);
      expect(await change(whatsApp, MessageChange.react(id, '')), isEmpty);
      await change(
        whatsApp,
        MessageChange.edit('B1', at: now),
        text: '**At 8**',
      );
      await change(whatsApp, MessageChange.delete(const ['B1', 'B2'], at: now));
      expect(whatsApp.client.log, [
        'react $anaId A1: 👍',
        'react $anaId A1: ',
        'edit $anaId B1: *At 8*',
        'revoke $anaId B1',
        'revoke $anaId B2',
      ]);
    });

    test('takes only an emoji for a reaction', () async {
      await whatsApp.client.receive('Hi', from: anaNumber, id: 'A1');
      final id = (whatsApp.link.events.single as MessageReceived).messageId!;
      whatsApp.client.log.clear();
      for (final sign in ['ok', ':+1:', '👍👍', '\uFE0F', '1']) {
        expect(
          await change(whatsApp, MessageChange.react(id, sign)),
          startsWith('refused: The messenger does not have this reaction'),
          reason: sign,
        );
      }
      expect(whatsApp.client.log, isEmpty);
      for (final sign in [
        '❤️',
        '👍🏽',
        '🤷‍♂️',
        '👨‍💻',
        '🇪🇸',
        '1️⃣',
        '🏴󠁧󠁢󠁥󠁮󠁧󠁿',
      ]) {
        expect(await change(whatsApp, MessageChange.react(id, sign)), [sign]);
      }
    });

    test('does not pretend that a late change works', () async {
      final outcome = await change(
        whatsApp,
        MessageChange.edit('B1', at: now.subtract(const Duration(minutes: 16))),
        text: 'At 8',
      );
      expect(outcome, startsWith('refused: The message is gone, or it is too'));
      expect(
        await change(
          whatsApp,
          MessageChange.delete(const [
            'B1',
          ], at: now.subtract(const Duration(hours: 49))),
        ),
        outcome,
      );
      expect(whatsApp.client.log, isEmpty);
    });
  });

  test(
    'with the number of the owner it touches other chats only when agreed',
    () async {
      final whatsApp = await Connected.open({'mode': 'self'});
      for (final (it, text) in [
        (MessageChange.react('A1', '👍'), ''),
        (MessageChange.edit('B1', at: now), 'x'),
        (MessageChange.delete(const ['B1'], at: now), ''),
      ]) {
        for (final other in [anaId, anaLid, familyId, 'nonsense']) {
          expect(
            await change(whatsApp, it, to: other, text: text),
            startsWith('refused: '),
          );
        }
      }
      expect(whatsApp.client.log, isEmpty);
      await change(
        whatsApp,
        MessageChange.edit('B1', at: now),
        to: ownId,
        text: 'At 8',
      );
      expect(whatsApp.client.log.single, startsWith('edit $ownId B1: '));
      await change(
        whatsApp,
        MessageChange.delete(const ['B1'], at: now),
        isApproved: true,
      );
      expect(whatsApp.client.log.last, 'revoke $anaId B1');
    },
  );
}
