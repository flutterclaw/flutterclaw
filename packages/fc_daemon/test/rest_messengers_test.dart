import 'dart:convert';
import 'dart:io';

import 'package:fc_channels/fc_channels.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../../fc_channels/test/signal/fake_signal.dart';
import 'support/moved_phone.dart';

/// What 2.0.0 had no place for on a messenger comes with this version: who the
/// user is where everybody could write, the chat to which the results of their
/// routines went, and a Signal server that wants a password.
void main() {
  // Version 1 answered everybody, and 2.0.0 asked about each of them.
  const everybody = {'dm_policy': 'open', 'allow_from': <String>[]};
  const asked = {'dm_policy': 'ask', 'allow_from': null};
  late MovedPhone phone;
  setUp(() => phone = MovedPhone('moved'));

  JsonMap settingsOf(MovedPhone phone, String id) =>
      phone.settings.object('channels')!.object(id)!;

  ChannelView viewOf(LocalNode node, String id) =>
      node.channels.channels.singleWhere((channel) => channel.id == id);

  /// The chat that gets what the routines say, or null for the app.
  String? resultsOf(LocalNode node) =>
      switch (node.runtime.cron.find('morning')!.deliver) {
        final chat? => '${chat.channel}:${chat.chatId}',
        null => null,
      };

  /// What was said in the conversation to which the next message in [place] goes.
  List<String> saidIn(LocalNode node, String place) {
    final sessions = node.runtime.sessions;
    final id = sessions.findByKey('agent:default:$place')!.id;
    return [
      for (final message
          in sessions.messages(id, const MessageQuery(limit: 20)).messages)
        message.text,
    ];
  }

  Matcher goesOnFrom(String chat, {required String withText}) => allOf(
    contains('Hello from $chat'),
    containsAllInOrder(['Hello from $chat', withText, 'ok']),
  );

  group('Telegram, where everybody could write', () {
    test('the only one is let in, and has it all back', () async {
      phone.hadOnly('telegram', then: everybody, now: asked, chats: ['100']);
      await phone.moveRest();
      expect(settingsOf(phone, 'telegram')['allow_from'], ['100']);
      final (:node, :channels) = await phone.start();
      final telegram = channels['telegram']!;
      // What was due in the morning.
      await until(() => telegram.sent.isNotEmpty);
      expect(telegram.sent.single.target.chatId, '100');
      expect(viewOf(node, 'telegram').unclaimed, ['100']);
      await telegram.receive('Do you remember?', from: '100');
      await until(() => telegram.sent.length > 1);
      expect(
        saidIn(node, 'telegram:direct:100'),
        goesOnFrom('telegram:100', withText: 'Do you remember?'),
      );
    });

    test('of several each is offered, and one tap brings it back', () async {
      phone.hadOnly(
        'telegram',
        then: everybody,
        now: asked,
        chats: ['100', '200'],
      );
      File('${phone.old.path}/credentials/telegram-pairing.json')
        ..parent.createSync()
        ..writeAsStringSync(
          jsonEncode([
            {'channel': 'telegram', 'senderId': '100', 'senderName': 'Ana'},
          ]),
        );
      await phone.moveRest();
      expect(settingsOf(phone, 'telegram'), isNot(contains('allow_from')));
      final (:node, :channels) = await phone.start();
      expect(viewOf(node, 'telegram').unclaimed, ['200', '100']);
      expect(viewOf(node, 'telegram').names, {'100': 'Ana'});
      expect(resultsOf(node), isNull);

      await node.channels.configure(
        'telegram',
        settings: {
          'owners': ['100'],
        },
      );
      await until(() => resultsOf(node) == 'telegram:100');
      await channels['telegram']!.receive('Do you remember?', from: '100');
      await until(() => channels['telegram']!.sent.isNotEmpty);
      expect(
        saidIn(node, 'telegram:direct:100'),
        goesOnFrom('telegram:100', withText: 'Do you remember?'),
      );
    });

    test('whom the user has decided about since stays as they are', () async {
      Future<void> stays(JsonMap now, {String? denied, String? token}) async {
        final phone = MovedPhone('moved')
          ..hadOnly(
            'telegram',
            then: everybody,
            now: {...asked, ...now},
            chats: ['100'],
          );
        if (denied != null) {
          phone.store(
            'app.channels.telegram.requests',
            jsonEncode({
              'waiting': <Object>[],
              'denied': {denied: today.millisecondsSinceEpoch},
            }),
          );
        }
        if (token != null) {
          phone.host.secrets.values['channel_telegram_token'] = token;
        }
        await phone.moveRest();
        expect(settingsOf(phone, 'telegram')['allow_from'], now['allow_from']);
        final (:node, channels: _) = await phone.start();
        expect(viewOf(node, 'telegram').unclaimed, isEmpty);
        expect(resultsOf(node), isNull);
        await node.close();
      }

      // They took the last one off the list.
      await stays({'allow_from': <String>[]});
      await stays({}, denied: '100');
      await stays({'dm_policy': 'allowlist'});
      await stays({
        'owners': ['300'],
      });
      // It is another bot.
      await stays({}, token: 'other');
    });
  });

  test('on Discord it is known with the next message', () async {
    phone.hadOnly(
      'discord',
      then: everybody,
      now: asked,
      chats: ['41', '42', '43'],
    );
    await phone.moveRest();
    expect(settingsOf(phone, 'discord'), isNot(contains('allow_from')));
    final (:node, :channels) = await phone.start();
    expect(resultsOf(node), isNull);
    final discord = channels['discord']!..isPrivate = (id) async => id == '42';
    await discord.deliver(
      MessageReceived(
        id: 'n1',
        chat: const ChatRef(id: '42', kind: ChatKind.direct),
        sender: const SenderRef(id: '7', name: 'Ana'),
        at: today,
        text: 'Do you remember?',
      ),
    );
    await until(() => discord.sent.isNotEmpty);
    expect(settingsOf(phone, 'discord')['allow_from'], ['7']);
    expect(viewOf(node, 'discord').unclaimed, ['7']);
    expect(
      saidIn(node, 'discord:direct:42'),
      goesOnFrom('discord:9001', withText: 'Do you remember?'),
    );
    await until(() => resultsOf(node) == 'discord:42');
  });

  group('Signal', () {
    late FakeSignal server;
    setUp(() async {
      server = await FakeSignal.start();
      addTearDown(server.close);
    });

    /// Version 1 had one chat, under the number of the person. [then] is the
    /// address of the server there and [now] that of 2.0.0.
    void hadSignal({required String then, required String? now}) =>
        phone.hadOnly(
          'signal',
          then: {
            'enabled': true,
            'api_url': then,
            'account': ownNumber,
            'allow_from': [friend],
          },
          now: {
            'enabled': now != null,
            'url': ?now,
            'number': ownNumber,
            'dm_policy': 'allowlist',
            'allow_from': [friend],
          },
          chats: [friend],
        );

    Future<LocalNode> start() async {
      await phone.moveRest();
      final node = await phone.startWith(const [SignalChannel()]);
      await until(() => viewOf(node, 'signal').state == 'connected');
      return node;
    }

    void write(String text) =>
        server.push(incoming(text, timestamp: today.millisecondsSinceEpoch));

    List<(Object?, String)> sent() => [
      for (final request in server.of('/v2/send'))
        (
          (request.json['recipients']! as List).single,
          '${request.json['message']}',
        ),
    ];

    test('a chat goes on, and results arrive at the number', () async {
      hadSignal(then: server.url, now: server.url);
      final node = await start();
      expect(resultsOf(node), 'signal:$friend');
      // What was due in the morning.
      await until(() => sent().isNotEmpty);
      expect(sent().single, (friend, 'ok'));

      write('Do you remember?');
      await until(() => sent().length > 1);
      expect(
        saidIn(node, 'signal:direct:$friendUuid'),
        goesOnFrom('telegram:100', withText: 'Do you remember?'),
      );
    });

    test('the chat that began with 2.0.0 goes on before the old one', () async {
      hadSignal(then: server.url, now: server.url);
      phone.hasBegun('signal', friendUuid);
      final node = await start();
      expect(resultsOf(node), 'signal:$friend');
      write('Do you remember?');
      await until(() => sent().length > 1);
      expect(
        saidIn(node, 'signal:direct:$friendUuid'),
        goesOnFrom('discord:9002', withText: 'Do you remember?'),
      );
      final sessions = node.runtime.sessions;
      final old = sessions.search('"telegram:100"').single.session;
      expect(old.chatId, friendUuid);
      expect(
        sessions.resolve(old.id),
        sessions.findByKey('agent:default:signal:direct:$friendUuid')!.id,
      );
    });

    // Version 1 sent what stands before the host as it is.
    const login = 'ana:password%21of-a-test';
    String withLogin() => server.url.replaceFirst('//', '//$login@');

    test('a server that wants a password works again', () async {
      hadSignal(then: withLogin(), now: null);
      final node = await start();
      expect(
        {for (final request in server.requests) request.authorization},
        {'Basic ${base64.encode(utf8.encode(login))}'},
      );
      await until(() => sent().isNotEmpty);
      expect(sent().single, (friend, 'ok'));
      await node.close();

      final (now, asNew) = (
        await phone.contents(),
        await phone.movedInByThisVersion(),
      );
      expect(now.settings['channels'], asNew.settings['channels']);
      expect('${now.settings}', isNot(contains('password')));
      expect(now.secrets['channel_signal_login'], login);
      expect(asNew.secrets['channel_signal_login'], login);
    });

    test('but not when the user has set up another one since', () async {
      for (final change in [
        {'enabled': true, 'url': 'http://signal.example.com'},
        {'number': '+34611111111'},
      ]) {
        phone = MovedPhone('moved');
        hadSignal(then: withLogin(), now: null);
        phone.change({
          'channels': {'signal': change},
        });
        final before = settingsOf(phone, 'signal');
        await phone.moveRest();
        expect(settingsOf(phone, 'signal'), before);
        expect(
          phone.host.secrets.values,
          isNot(contains('channel_signal_login')),
        );
      }
    });

    test('one that was off has its address and stays off', () async {
      hadSignal(then: withLogin(), now: null);
      phone.changeOld({
        'channels': {
          'signal': {'enabled': false},
        },
      });
      await phone.moveRest();
      final signal = settingsOf(phone, 'signal');
      expect((signal['enabled'], signal['url']), (false, server.url));
      expect(phone.host.secrets.values['channel_signal_login'], login);
    });
  });
}
