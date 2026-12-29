import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_channels/src/adapter/service_client.dart';
import 'package:fc_channels/src/core/local_channel_hub.dart';
import 'package:fc_channels/src/signal/signal_channel.dart';
import 'package:fc_channels/src/telegram/telegram_channel.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../../fc_runtime/test/migration/support.dart';
import 'discord/fake_discord.dart' as discord;
import 'discord/support.dart' show Answer;
import 'signal/fake_signal.dart' as signal;
import 'telegram/fake_telegram.dart' as telegram;

/// What people had with the messengers of version 1 goes on after the update:
/// with its files, the real migration and servers on this computer.
void main() {
  late UpdatedPhone phone;
  late LocalRuntime runtime;
  late LocalChannelHub hub;
  setUp(() => phone = UpdatedPhone());

  /// The settings of version 1 for the only messenger.
  void hadMessenger(String id, JsonMap settings) => phone.legacy.config({
    'channels': {
      id: {'enabled': true, ...settings},
    },
  });

  /// A conversation of version 1, which was on its list.
  void hadChat(String key) {
    final chat = phone.legacy.transcript(key)
      ..user('The dog is called Rex')
      ..assistant('Noted');
    phone.legacy.index([chat.entry(key, lastActivity: updateTime)]);
  }

  /// Updates, and connects [kind] to its server.
  Future<void> update(ChannelKind kind) async {
    runtime = await phone.update();
    await runtime.models.connect('fake', apiKey: 'test-key');
    final http = ServiceClient();
    addTearDown(http.close);
    hub = LocalChannelHub(
      runtime,
      kinds: [kind],
      http: http,
      partsWindow: const Duration(milliseconds: 5),
    );
    addTearDown(hub.close);
    runtime.attachChannels(hub);
    await hub.start();
  }

  SessionRecord? at(String place) =>
      runtime.sessions.findByKey('agent:default:$place');

  /// Waits for the answer to [text] in the conversation at [place], and returns
  /// everything in it.
  Future<List<String>> answered(String place, String text) async {
    List<String> read() => switch (at(place)) {
      null => const [],
      final session => transcriptOf(runtime, session.id),
    };
    bool isThere(List<String> lines) {
      final asked = lines.indexWhere((line) => line.endsWith(text));
      return asked >= 0 && asked + 1 < lines.length;
    }

    await telegram.until(() => isThere(read()));
    return read();
  }

  /// That of [hadChat] with [text], which was answered there.
  Matcher goesOnWith(String text) => equals([
    'user: The dog is called Rex',
    'assistant: Noted',
    endsWith(text),
    'assistant: ok',
  ]);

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
      hadMessenger('discord', {
        'token': phone.legacy.secret('discord', discord.token),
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
      hadChat('discord:42');
      await update(server.channel);
      await write('42', 'What is it called?');
      expect(
        await answered('discord:group:42', 'What is it called?'),
        goesOnWith('What is it called?'),
      );
      expect(at('discord:direct:42'), isNull);
      expect(at('discord:group:42')!.chatType, 'group');
      expect(runtime.config.value('channels.discord.groups'), {
        '42': {'enabled': true, 'require_mention': false},
      });
      await telegram.until(() => server.posts('42').isNotEmpty);
    });

    test('a thread goes on, and is answered', () async {
      hadChat('discord:77');
      await update(server.channel);
      await write('77', 'What is it called?');
      const place = 'discord:group:99:thread:77';
      expect(
        await answered(place, 'What is it called?'),
        goesOnWith('What is it called?'),
      );
      expect(at(place)!.threadId, '77');
      // The rules know the channel in which the thread is.
      expect(runtime.config.value('channels.discord.groups'), {
        '99': {'enabled': true, 'require_mention': false},
      });
      await telegram.until(() => server.posts('77').isNotEmpty);
    });
  });

  test('a Telegram group with topics goes on in General', () async {
    final server = await telegram.FakeTelegram.start();
    addTearDown(server.close);
    hadMessenger('telegram', {
      'token': phone.legacy.secret('telegram', telegram.token),
      'dm_policy': 'pairing',
    });
    const team = -1001234567890;
    hadChat('telegram:$team');
    await update(TelegramChannel(baseUrl: server.url));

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
      await answered('telegram:group:$team', 'What is it called?'),
      goesOnWith('What is it called?'),
    );
    await telegram.until(() => server.of('sendMessage').isNotEmpty);
    expect(
      server.of('sendMessage').single.params,
      isNot(contains('message_thread_id')),
    );

    write(2, 'Something else', topic: 5);
    expect(await answered('telegram:group:$team:thread:5', 'Something else'), [
      endsWith('Something else'),
      'assistant: ok',
    ]);
  });

  group('Signal', () {
    const place = 'signal:direct:${signal.friendUuid}';
    late signal.FakeSignal server;
    setUp(() async {
      server = await signal.FakeSignal.start();
      addTearDown(server.close);
      hadMessenger('signal', {
        'api_url': server.url,
        'account': signal.ownNumber,
        'allow_from': [signal.friend],
      });
      // Version 1 knew people by their number.
      hadChat('signal:${signal.friend}');
    });

    /// The number and the id of the person are in every message.
    void write(String text) => server.push(
      signal.incoming(text, timestamp: updateTime.millisecondsSinceEpoch),
    );

    test('a chat goes on', () async {
      await update(const SignalChannel());
      write('What is it called?');
      expect(
        await answered(place, 'What is it called?'),
        goesOnWith('What is it called?'),
      );
      expect(at('signal:direct:${signal.friend}'), isNull);
      expect(sessionsOf(runtime), hasLength(1));
    });

    test('the chat that 2.0.0 had begun goes on, before the old one', () async {
      await update(const SignalChannel());
      final since = await runtime.sessions.create(
        const NewSession(
          requestId: 'since',
          source: 'signal',
          key: 'agent:default:$place',
          chatId: signal.friendUuid,
          chatType: 'direct',
        ),
        by: Principal.owner,
      );
      await runtime.sessions.append(since.id, [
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
      expect(await answered(place, 'What is it called?'), [
        'user: Good morning',
        'assistant: Good morning, Ana',
        endsWith('What is it called?'),
        'assistant: ok',
      ]);
      expect(at(place)!.id, since.id);
      final old = runtime.sessions.search('Rex').single.session;
      expect(transcriptOf(runtime, old.id), [
        'user: The dog is called Rex',
        'assistant: Noted',
      ]);
      expect(old.endedAt, isNotNull);
      expect(runtime.sessions.resolve(old.id), since.id);
    });

    test('the results of a routine arrive', () async {
      phone.legacy.writeJson('workspace/cron/jobs.json', [
        {
          'id': 'daily',
          'name': 'Daily',
          'task': 'Say good morning',
          'cron_expression': '0 9 * * *',
          'repeat': true,
          'enabled': true,
        },
      ]);
      await update(const SignalChannel());
      phone.model.says('Good morning, Ana');
      await runtime.cron.trigger('daily', requestId: 'r', by: Principal.owner);
      await telegram.until(() => server.of('/v2/send').isNotEmpty);
      final sent = server.of('/v2/send').single.json;
      expect(sent['recipients'], [signal.friend]);
      expect(sent['message'], contains('Good morning, Ana'));
    });
  });
}
