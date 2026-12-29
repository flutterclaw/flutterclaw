import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../discord/support.dart';
import '../shared/changes.dart';
import 'fake_slack.dart';

void main() {
  late FakeSlack slack;
  late ChannelAdapter adapter;

  setUp(() async {
    slack = await startSlack();
    adapter = slack.channel.open(
      setupWith({'bot_token': botToken, 'app_token': appToken}),
    );
  });

  Future<Object> change(MessageChange change, [String text = '']) async => told(
    await changeIn(
      adapter,
      const DeliveryTarget(channel: 'slack', chatId: 'C1'),
      change,
      text: text,
    ),
  );

  Iterable<String> reactions() => slack.requests.map(
    (it) =>
        '${it.path.split('/').last} ${it.form['timestamp']} '
        '${it.form['name']}',
  );

  test('reacts with names, and shows one sign at a time', () async {
    expect(await change(MessageChange.react('9.1', '👍')), ['👍']);
    await change(MessageChange.react('9.1', ':party_parrot:', previous: '👍'));
    await change(MessageChange.react('9.1', ''));
    expect(reactions(), [
      'reactions.add 9.1 +1',
      'reactions.add 9.1 party_parrot',
      'reactions.remove 9.1 +1',
      'reactions.remove 9.1 eyes',
    ]);
    expect(
      await change(MessageChange.react('9.1', '🦖')),
      startsWith('refused: The messenger does not have this reaction'),
    );
  });

  test('a reaction that stands there already is fine', () async {
    slack.rest = (request) => Answer({
      'ok': false,
      'error': request.path.endsWith('add') ? 'already_reacted' : 'no_reaction',
    });
    expect(await change(MessageChange.react('9.1', '👍', previous: '🎉')), [
      '👍', //
    ]);
    slack.rest = (_) => const Answer({'ok': false, 'error': 'missing_scope'});
    expect(
      await change(MessageChange.react('9.1', '👍')),
      startsWith('refused: '),
    );
  });

  test('corrects, and deletes texts and files', () async {
    expect(await change(MessageChange.edit('170.1'), 'At 8 <!channel>'), [
      '170.1', //
    ]);
    expect(await change(const MessageChange.delete(['170.1', 'F0AB'])), [
      '170.1', 'F0AB', //
    ]);
    final [update, delete, file] = slack.requests;
    expect(update.path, '/api/chat.update');
    expect(update.form['ts'], '170.1');
    expect(update.form['markdown_text'], 'At 8 <\u200b!channel>');
    expect(delete.path, '/api/chat.delete');
    expect(delete.form['ts'], '170.1');
    expect(file.path, '/api/files.delete');
    expect(file.form['file'], 'F0AB');
    expect(
      await change(const MessageChange.delete(['response'])),
      startsWith('refused: The messenger cannot do that'),
    );
  });
}
