import 'package:fc_channels/src/telegram/telegram_adapter.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../shared/changes.dart';
import 'fake_telegram.dart';

void main() {
  late FakeTelegram server;
  late TelegramAdapter adapter;

  setUp(() async {
    server = await FakeTelegram.start();
    adapter = adapterFor(server, clock: ManualClock());
  });
  tearDown(() => server.close());

  Future<Object> change(MessageChange change, [String text = '']) async => told(
    await changeIn(
      adapter,
      const DeliveryTarget(channel: 'telegram', chatId: '7'),
      change,
      text: text,
    ),
  );

  test('sets the nearest reaction there is, and takes it back', () async {
    for (final sign in ['👍', '👍🏽', '✅', '❤️', '😂', '']) {
      server.answer('setMessageReaction', Answer.ok(true));
      await change(MessageChange.react('42', sign));
    }
    final calls = server.of('setMessageReaction');
    expect(calls.first.params, {
      'chat_id': 7,
      'message_id': 42,
      'reaction': [
        {'type': 'emoji', 'emoji': '👍'},
      ],
    });
    expect(
      [
        for (final call in calls)
          call.params.objects('reaction').firstOrNull?['emoji'],
      ],
      ['👍', '👍', '👍', '❤', '🤣', null],
    );
  });

  test('says which reactions there are when none is near', () async {
    final result = await change(MessageChange.react('42', '🦖'));
    expect(result, startsWith('refused: The messenger does not have this'));
    expect(result, contains('👍'));
    expect(server.calls, isEmpty);
  });

  test('corrects a text with its marks, also a second time', () async {
    server
      ..answer('editMessageText', Answer.ok(true))
      ..answer(
        'editMessageText',
        Answer.error(400, 'Bad Request: message is not modified: same'),
      );
    expect(await change(MessageChange.edit('100'), '**At 8**'), ['100']);
    expect(await change(MessageChange.edit('100'), '**At 8**'), ['100']);
    final params = server.of('editMessageText').first.params;
    expect(params['message_id'], 100);
    expect(params['text'], 'At 8');
    expect(params.objects('entities').single['type'], 'bold');
    expect(
      await change(MessageChange.edit('100'), 'word ' * 2000),
      'refused: The text is too long for one message.',
    );
  });

  test('corrects without the marks that Telegram does not take', () async {
    server
      ..answer(
        'editMessageText',
        Answer.error(400, "Bad Request: can't parse entities: wrong offset"),
      )
      ..answer('editMessageText', Answer.ok(true));
    expect(await change(MessageChange.edit('100'), '**At 8**'), ['100']);
    final last = server.of('editMessageText').last.params;
    expect(last['text'], 'At 8');
    expect(last['entities'], isNull);
  });

  test('deletes each part, and what is gone counts as deleted', () async {
    server
      ..answer('deleteMessage', Answer.ok(true))
      ..answer(
        'deleteMessage',
        Answer.error(400, 'Bad Request: message to delete not found'),
      );
    expect(await change(const MessageChange.delete(['100', '101'])), [
      '100', '101', //
    ]);
    expect(
      server.of('deleteMessage').map((call) => call.params['message_id']),
      [100, 101],
    );
  });

  test('says when it is too late, and waits without a connection', () async {
    server
      ..answer(
        'deleteMessage',
        Answer.error(400, "Bad Request: message can't be deleted"),
      )
      ..answer('deleteMessage', const Answer.drop());
    const delete = MessageChange.delete(['100']);
    expect(await change(delete), startsWith('refused: The message is gone'));
    expect(await change(delete), startsWith('later: '));
  });
}
