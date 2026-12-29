import 'dart:convert';

import 'package:fc_channels/src/signal/signal_channel.dart';
import 'package:fc_channels/src/telegram/telegram_channel.dart';
import 'package:test/test.dart';

import '../discord/fake_discord.dart' as discord;
import '../discord/support.dart' show Answer, FakeSocket;
import '../signal/fake_signal.dart' as signal;
import '../telegram/fake_telegram.dart' as telegram;
import 'support.dart';

/// Where version 1 answered everybody it did not know who the user is, and it
/// sent the results of routines into every chat. After the update the user has
/// their own chat back, and nobody else gets what is theirs.
void main() {
  late Version1Phone phone;
  setUp(() => phone = Version1Phone());

  group('Telegram', () {
    late telegram.FakeTelegram server;
    setUp(() async {
      server = await telegram.FakeTelegram.start();
      addTearDown(server.close);
      phone
        ..hadMessenger('telegram', {
          'token': phone.secret('telegram', telegram.token),
          'dm_policy': 'open',
          'allow_from': <String>[],
        })
        ..hadRoutine();
    });

    Future<void> update() => phone.update(TelegramChannel(baseUrl: server.url));

    void write(int id, String text, {required int from}) => server.push(
      telegram.message(
        id,
        text: text,
        chat: telegram.privateChat(from),
        from: telegram.user(from),
        extra: {'date': updateTime.millisecondsSinceEpoch ~/ 1000},
      ),
    );

    List<Object?> chatsOf(String text) => [
      for (final call in server.of('sendMessage'))
        if (call.raw.contains(text)) call.params['chat_id'],
    ];

    test('the only one who wrote goes on, and gets the results', () async {
      phone.hadChat('telegram:100');
      await update();
      write(1, 'What is it called?', from: 100);
      expect(
        await phone.answered('telegram:direct:100', 'What is it called?'),
        goesOnWith('What is it called?'),
      );
      await phone.run('The weather is fine');
      await until(() => chatsOf('The weather is fine').isNotEmpty);
      expect(chatsOf('The weather is fine').map((id) => '$id'), ['100']);
      // Everybody else still can write, without what is there.
      write(2, 'Who are you?', from: 300);
      await phone.answered('telegram:stranger:300', 'Who are you?');
    });

    test('of several one tap brings everything back', () async {
      phone
        ..hadChat('telegram:200')
        ..hadChat('telegram:100');
      await update();
      expect(phone.view.unclaimed, ['100', '200']);
      write(1, 'What is it called?', from: 200);
      await phone.answered('telegram:stranger:200', 'What is it called?');
      expect(phone.resultsGoTo, isNull);

      await phone.hub.configure(
        'telegram',
        settings: {
          'owners': ['200'],
        },
      );
      expect(phone.view.unclaimed, isEmpty);
      await until(() => phone.resultsGoTo == '200');
      write(2, 'And now?', from: 200);
      expect(
        await phone.answered('telegram:direct:200', 'And now?'),
        goesOnWith('And now?'),
      );
    });
  });

  group('Discord', () {
    late discord.FakeDiscord server;
    late FakeSocket socket;
    setUp(() async {
      server = await discord.startDiscord();
      server.rest = (request) => switch (request.path) {
        '/api/channels/42' || '/api/channels/43' => const Answer({'type': 1}),
        _ => null,
      };
      phone
        ..hadMessenger('discord', {
          'token': phone.secret('discord', discord.token),
          'dm_policy': 'open',
          'allow_from': <String>[],
        })
        ..hadRoutine();
    });

    Future<void> update() async {
      await phone.update(server.channel);
      socket = await server.socket();
    }

    void write(
      String channel,
      String text, {
      required String from,
      String? guildId,
      int number = 2,
    }) => server.dispatch(
      socket,
      'MESSAGE_CREATE',
      number,
      discord.discordMessage(
        id: '${500 + number}',
        channelId: channel,
        guildId: guildId,
        authorId: from,
        content: text,
      ),
    );

    test('the only one goes on, and gets the results', () async {
      phone
        ..hadChat('discord:42')
        // A channel of a server. Nobody can tell from its number.
        ..hadChat('discord:99');
      await update();
      expect(phone.resultsGoTo, isNull);
      write('42', 'What is it called?', from: '7');
      expect(
        await phone.answered('discord:direct:42', 'What is it called?'),
        goesOnWith('What is it called?'),
      );
      expect(phone.settings['allow_from'], ['7']);
      expect(phone.view.unclaimed, ['7']);
      await until(() => phone.resultsGoTo == '42');

      await phone.run('The weather is fine');
      await until(
        () => server
            .posts('42')
            .any((post) => '${post.json}'.contains('The weather is fine')),
      );
    });

    test('of several the user says who they are once they wrote', () async {
      phone
        ..hadChat('discord:43')
        ..hadChat('discord:42');
      await update();
      write('42', 'What is it called?', from: '7');
      await phone.answered('discord:stranger:42', 'What is it called?');
      expect(phone.settings['allow_from'], isNull);
      expect(phone.view.unclaimed, ['7']);
      expect(phone.view.names, {'7': 'Ada'});

      await phone.hub.configure(
        'discord',
        settings: {
          'owners': ['7'],
        },
      );
      write('42', 'And now?', from: '7', number: 3);
      expect(
        await phone.answered('discord:direct:42', 'And now?'),
        goesOnWith('And now?'),
      );
      await until(() => phone.resultsGoTo == '42');
    });

    test('results do not go to a group with only that person', () async {
      phone.hadChat('discord:99');
      await update();
      write('99', 'What is it called?', from: '7', guildId: '900');
      await phone.answered('discord:group:99', 'What is it called?');
      await phone.runtime.events.first;
      expect(phone.resultsGoTo, isNull);
    });
  });

  group('Signal', () {
    const other = '+15557654321';
    const otherUuid = '33333333-3333-3333-3333-333333333333';
    late signal.FakeSignal server;
    late int now;
    setUp(() async {
      now = updateTime.millisecondsSinceEpoch;
      server = await signal.FakeSignal.start();
      addTearDown(server.close);
    });

    void write(String text, {required String number, required String uuid}) =>
        server.push(
          signal.envelope(
            source: number,
            uuid: uuid,
            timestamp: ++now,
            data: {'timestamp': now, 'message': text},
          ),
        );

    /// Two people have written, and version 1 answered everybody.
    Future<void> updateWithTwo() async {
      phone
        ..hadMessenger('signal', {
          'api_url': server.url,
          'account': signal.ownNumber,
        })
        ..hadRoutine()
        ..hadChat('signal:${signal.friend}')
        ..hadChat('signal:$other');
      await phone.update(const SignalChannel());
      expect(phone.view.unclaimed, [other, signal.friend]);
    }

    test('the only one who wrote goes on, and gets the results', () async {
      phone
        ..hadMessenger('signal', {
          'api_url': server.url,
          'account': signal.ownNumber,
        })
        ..hadRoutine()
        ..hadChat('signal:${signal.friend}');
      await phone.update(const SignalChannel());
      expect(phone.view.unclaimed, [signal.friend]);
      expect(phone.resultsGoTo, signal.friend);
      server.push(
        signal.incoming(
          'What is it called?',
          timestamp: updateTime.millisecondsSinceEpoch,
        ),
      );
      expect(
        await phone.answered(
          'signal:direct:${signal.friendUuid}',
          'What is it called?',
        ),
        goesOnWith('What is it called?'),
      );
    });

    test('of several the user says who they are by their number', () async {
      await updateWithTwo();

      // Signal knows both of them by another id. Whoever the user turns down is
      // not in the question any more.
      write('Who is this?', number: other, uuid: otherUuid);
      await until(() => phone.hub.requests.isNotEmpty);
      await phone.hub.decide(phone.hub.requests.single.id, allow: false);
      expect(phone.view.unclaimed, [signal.friend]);

      // The user is let in with their answer, and no request of theirs waits.
      write('Hello?', number: signal.friend, uuid: signal.friendUuid);
      await until(() => phone.hub.requests.isNotEmpty);
      await phone.hub.configure(
        'signal',
        settings: {
          'owners': [signal.friend],
        },
      );
      expect(phone.hub.requests, isEmpty);
      await until(() => phone.resultsGoTo == signal.friend);
      write(
        'What is it called?',
        number: signal.friend,
        uuid: signal.friendUuid,
      );
      expect(
        await phone.answered(
          'signal:direct:${signal.friendUuid}',
          'What is it called?',
        ),
        goesOnWith('What is it called?'),
      );
    });

    test('or with their request, which has another id', () async {
      await updateWithTwo();
      write('Hello?', number: signal.friend, uuid: signal.friendUuid);
      await until(() => phone.hub.requests.isNotEmpty);
      final request = phone.hub.requests.single;
      expect(request.senderId, signal.friendUuid);
      await phone.hub.decide(request.id, allow: true);
      await phone.hub.configure(
        'signal',
        settings: {
          'owners': [signal.friendUuid],
        },
      );
      await until(() => phone.resultsGoTo == signal.friend);
      await phone.run('The weather is fine');
      await until(
        () => server
            .of('/v2/send')
            .any((sent) => '${sent.json['message']}'.contains('The weather')),
      );
      expect(server.of('/v2/send').last.json['recipients'], [signal.friend]);
    });

    test('a server behind a proxy that wants a password goes on', () async {
      // Version 1 sent what stands before the host as it is.
      const login = 'ana:password%21of-a-test';
      final url = Uri.parse(server.url);
      phone.hadMessenger('signal', {
        'api_url': 'http://$login@${url.host}:${url.port}',
        'account': signal.ownNumber,
      });
      await phone.update(const SignalChannel());
      await until(() => phone.view.state == 'connected');
      expect(
        {for (final request in server.requests) request.authorization},
        {'Basic ${base64.encode(utf8.encode(login))}'},
      );
      expect(phone.settings['url'], server.url);
      expect(phone.keychain['channel_signal_login'], login);
      expect(phone.files, isNot(contains('password')));
    });
  });
}
