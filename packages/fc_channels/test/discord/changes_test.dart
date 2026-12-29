import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../shared/changes.dart';
import 'fake_discord.dart';
import 'support.dart';

void main() {
  late FakeDiscord discord;
  late ChannelAdapter adapter;

  setUp(() async {
    discord = await startDiscord();
    adapter = discord.channel.open(setupWith({'token': token}));
  });

  Future<Object> change(MessageChange change, [String text = '']) async => told(
    await changeIn(
      adapter,
      const DeliveryTarget(channel: 'discord', chatId: '42', threadId: '43'),
      change,
      text: text,
    ),
  );

  Iterable<String> requests() => discord.requests.map(
    (it) => '${it.method} ${Uri.decodeComponent(it.path)}'.replaceFirst(
      '/api/channels/43/messages/',
      '',
    ),
  );

  test('puts one reaction in the place of the other', () async {
    expect(await change(MessageChange.react('55', '👍')), ['👍']);
    await change(MessageChange.react('55', '🎉', previous: '👍'));
    await change(MessageChange.react('55', '', previous: '🎉'));
    await change(MessageChange.react('55', ''));
    expect(requests(), [
      'PUT 55/reactions/👍/@me',
      'PUT 55/reactions/🎉/@me',
      'DELETE 55/reactions/👍/@me',
      'DELETE 55/reactions/🎉/@me',
      'DELETE 55/reactions/👀/@me',
    ]);
  });

  test('a heart with and without its color is one reaction', () async {
    await change(MessageChange.react('55', '\u2764', previous: '\u2764\uFE0F'));
    expect(requests(), ['PUT 55/reactions/\u2764/@me']);
  });

  test('corrects and deletes', () async {
    expect(await change(MessageChange.edit('9001'), 'At 8'), ['9001']);
    expect(await change(const MessageChange.delete(['9001', '9002'])), [
      '9001', '9002', //
    ]);
    expect(requests(), ['PATCH 9001', 'DELETE 9001', 'DELETE 9002']);
    expect(discord.requests.first.json['content'], 'At 8');
  });

  test('a command is no message, and one that is gone stays gone', () async {
    expect(
      await change(MessageChange.react('interaction:9', '👍')),
      startsWith('refused: The messenger cannot do that'),
    );
    expect(discord.requests, isEmpty);
    discord.rest = (_) =>
        const Answer({'code': 10008, 'message': 'Unknown'}, status: 404);
    expect(
      await change(MessageChange.edit('9001'), 'At 8'),
      startsWith('refused: The message is gone'),
    );
    expect(await change(const MessageChange.delete(['9001'])), ['9001']);
  });
}
