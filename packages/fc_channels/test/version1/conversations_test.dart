import 'package:fc_channels/src/signal/signal_channel.dart';
import 'package:fc_channels/src/telegram/telegram_channel.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../discord/fake_discord.dart' as discord;
import '../discord/support.dart' show Answer;
import '../signal/fake_signal.dart' as signal;
import '../telegram/fake_telegram.dart' as telegram;
import 'support.dart';

/// Conversations that people had on the messengers of version 1 go on after the
/// update: with its files, the real migration and servers on this computer.
void main() {
  late Version1Phone phone;
  setUp(() => phone = Version1Phone());

  group('Discord', () {
    late discord.FakeDiscord server;
    setUp(() async {
      server = await discord.startDiscord();
      server.rest = (request) => switch (request.path) {
        '/api/channels/77' => const Answer({
          'type': 11,
          'parent_id': '99',
          'name': 'plans',
        }),
        _ => null,
      };
      phone.hadMessenger('discord', {
        'token': phone.secret('discord', discord.token),
        'allow_from': ['7'],
      });
    });

    /// Somebody else than the owner writes, without a word to the agent.
    Future<void> write(String channel, String text) async {
      server.dispatch(
        await server.socket(),
        'MESSAGE_CREATE',
        2,
        discord.discordMessage(
          channelId: channel,
          guildId: '900',
          authorId: '8',
          content: text,
        ),
      );
    }

    test('a channel of a server goes on', () async {
      phone.hadChat('discord:42');
      await phone.update(server.channel);
      await write('42', 'What is it called?');
      expect(
        await phone.answered('discord:group:42', 'What is it called?'),
        goesOnWith('What is it called?'),
      );
      expect(phone.at('discord:direct:42'), isNull);
      expect(phone.at('discord:group:42')!.chatType, 'group');
      expect(phone.runtime.config.value('channels.discord.groups'), {
        '42': {'enabled': true, 'require_mention': false},
      });
      await until(() => server.posts('42').isNotEmpty);
    });

    test('a thread goes on, and is answered', () async {
      phone.hadChat('discord:77');
      await phone.update(server.channel);
      await write('77', 'What is it called?');
      const place = 'discord:group:99:thread:77';
      expect(
        await phone.answered(place, 'What is it called?'),
        goesOnWith('What is it called?'),
      );
      expect(phone.at(place)!.threadId, '77');
      // The rules know the channel in which the thread is.
      expect(phone.runtime.config.value('channels.discord.groups'), {
        '99': {'enabled': true, 'require_mention': false},
      });
      await until(() => server.posts('77').isNotEmpty);
    });
  });

  test('a Telegram group with topics goes on in General', () async {
    final server = await telegram.FakeTelegram.start();
    addTearDown(server.close);
    phone.hadMessenger('telegram', {
      'token': phone.secret('telegram', telegram.token),
      'dm_policy': 'pairing',
    });
    const team = -1001234567890;
    phone.hadChat('telegram:$team');
    await phone.update(TelegramChannel(baseUrl: server.url));

    void write(int id, String text, {int? topic}) => server.push(
      telegram.message(
        id,
        text: text,
        chat: telegram.groupChat(team, isForum: true),
        from: telegram.user(8),
        extra: {
          'date': updateTime.millisecondsSinceEpoch ~/ 1000,
          if (topic != null) ...{
            'is_topic_message': true,
            'message_thread_id': topic,
          },
        },
      ),
    );
    write(1, 'What is it called?');
    expect(
      await phone.answered('telegram:group:$team', 'What is it called?'),
      goesOnWith('What is it called?'),
    );
    await until(() => server.of('sendMessage').isNotEmpty);
    expect(
      server.of('sendMessage').single.params,
      isNot(contains('message_thread_id')),
    );

    write(2, 'Something else', topic: 5);
    expect(
      await phone.answered('telegram:group:$team:thread:5', 'Something else'),
      [endsWith('Something else'), 'assistant: ok'],
    );
  });

  group('Signal', () {
    const place = 'signal:direct:${signal.friendUuid}';
    late signal.FakeSignal server;
    setUp(() async {
      server = await signal.FakeSignal.start();
      addTearDown(server.close);
      phone.hadMessenger('signal', {
        'api_url': server.url,
        'account': signal.ownNumber,
        'allow_from': [signal.friend],
      });
      // Version 1 knew people by their number.
      phone.hadChat('signal:${signal.friend}');
    });

    /// The number and the id of the person are in every message.
    void write(String text) => server.push(
      signal.incoming(text, timestamp: updateTime.millisecondsSinceEpoch),
    );

    test('a chat goes on', () async {
      await phone.update(const SignalChannel());
      write('What is it called?');
      expect(
        await phone.answered(place, 'What is it called?'),
        goesOnWith('What is it called?'),
      );
      expect(phone.at('signal:direct:${signal.friend}'), isNull);
      expect(sessionsOf(phone.runtime), hasLength(1));
    });

    test('the chat that 2.0.0 had begun goes on, before the old one', () async {
      await phone.update(const SignalChannel());
      final since = await phone.runtime.sessions.create(
        const NewSession(
          requestId: 'since',
          source: 'signal',
          key: 'agent:default:$place',
          chatId: signal.friendUuid,
          chatType: 'direct',
        ),
        by: Principal.owner,
      );
      await phone.runtime.sessions.append(since.id, [
        for (final (role, text) in [
          ('user', 'Good morning'),
          ('assistant', 'Good morning, Ana'),
        ])
          MessageRecord(
            id: 0,
            sessionId: since.id,
            role: role,
            at: updateTime,
            text: text,
          ),
      ]);
      write('What is it called?');
      expect(await phone.answered(place, 'What is it called?'), [
        'user: Good morning',
        'assistant: Good morning, Ana',
        endsWith('What is it called?'),
        'assistant: ok',
      ]);
      expect(phone.at(place)!.id, since.id);
      final old = phone.runtime.sessions.search('Rex').single.session;
      expect(transcriptOf(phone.runtime, old.id), [
        'user: The dog is called Rex',
        'assistant: Noted',
      ]);
      expect(old.endedAt, isNotNull);
      expect(phone.runtime.sessions.resolve(old.id), since.id);
    });

    test('the results of a routine arrive', () async {
      phone.hadRoutine();
      await phone.update(const SignalChannel());
      await phone.run('Good morning, Ana');
      await until(() => server.of('/v2/send').isNotEmpty);
      final sent = server.of('/v2/send').single.json;
      expect(sent['recipients'], [signal.friend]);
      expect(sent['message'], contains('Good morning, Ana'));
    });
  });
}
