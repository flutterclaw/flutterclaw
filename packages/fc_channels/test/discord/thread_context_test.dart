import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'fake_discord.dart';
import 'phone.dart';
import 'support.dart';

void main() {
  test('what stands above in a thread is read when it begins', () async {
    final discord = await discordThat(
      (request) => request.method != 'GET'
          ? null
          : request.path.endsWith('/channels/T1')
          ? const Answer({'type': 11, 'name': 'Trip', 'parent_id': 'C1'})
          : request.path.contains('/channels/T1/messages')
          ? Answer([
              discordMessage(
                id: '90',
                channelId: 'T1',
                guildId: 'G1',
                authorId: '8',
                content: 'Hotel Sol costs 80, Luna 95',
              ),
            ])
          : null,
    );
    final phone = await TestRuntime.open(tearDown: addTearDown);
    await connect(phone, discord);
    discord.dispatch(
      await discord.socket(),
      'MESSAGE_CREATE',
      2,
      written('<@1000> which is cheaper?', channel: 'T1', guild: 'G1'),
    );
    await phone.until(() => discord.posts('T1').isNotEmpty);
    expect(asked(phone), contains('Hotel Sol costs 80'));
  });

  group('the message that a thread hangs on', () {
    final start = discordMessage(
      id: '80',
      channelId: 'C1',
      authorId: '8',
      content: 'Who books the hotel?',
    );

    Future<FakeDiscord> ask(Answer? Function(String path) thread) async {
      final discord = await discordThat(
        (request) => request.method != 'GET'
            ? null
            : request.path.endsWith('/channels/80')
            ? const Answer({'type': 11, 'name': 'Trip', 'parent_id': 'C1'})
            : thread(request.path),
      );
      final phone = await TestRuntime.open(tearDown: addTearDown);
      await connect(phone, discord);
      discord.dispatch(
        await discord.socket(),
        'MESSAGE_CREATE',
        2,
        written('<@1000> and now?', channel: '80', guild: 'G1'),
      );
      await phone.until(() => discord.posts('80').isNotEmpty);
      expect(asked(phone), contains('Ada: Who books the hotel?'));
      return discord;
    }

    test('comes with a short one', () async {
      final discord = await ask(
        (path) => path.contains('/channels/80/messages')
            ? Answer([
                {...discordMessage(id: '81'), 'content': 'Sol costs 80'},
                {
                  ...discordMessage(id: '80', content: ''),
                  'type': 21,
                  'referenced_message': start,
                },
              ])
            : null,
      );
      expect(discord.calls('GET', '/api/channels/C1/messages/80'), isEmpty);
    });

    test('is asked for when it is long ago', () async {
      await ask(
        (path) => path.contains('/channels/80/messages')
            ? Answer([discordMessage(id: '95', content: 'Sol costs 80')])
            : path.endsWith('/channels/C1/messages/80')
            ? Answer(start)
            : null,
      );
    });
  });

  test('a talk in a thread goes on until somebody else is meant', () async {
    final discord = await discordThat(
      (request) => request.method == 'GET' && request.path.endsWith('/T1')
          ? const Answer({'type': 11, 'name': 'Trip', 'parent_id': 'C1'})
          : null,
    );
    final phone = await TestRuntime.open(tearDown: addTearDown);
    await connect(phone, discord);
    final socket = await discord.socket();
    var number = 1;
    void write(String text, {String? answers}) => discord.dispatch(
      socket,
      'MESSAGE_CREATE',
      ++number,
      written(
        text,
        id: '50$number',
        channel: 'T1',
        guild: 'G1',
        referenced: answers == null
            ? null
            : discordMessage(id: '90', authorId: answers, content: 'Luna'),
      ),
    );
    write('<@1000> which hotel?');
    await phone.until(() => discord.posts('T1').length == 1);
    write('And how much is it?');
    await phone.until(() => discord.posts('T1').length == 2);
    write('Is that yours?', answers: '8');
    write('Nice');
    write('<@1000> and now?');
    await phone.until(() => discord.posts('T1').length == 3);
    expect(phone.model.requests, hasLength(3));
    expect(asked(phone), contains('Nice'));
  });
}
