import 'package:fc_channels/fc_channels.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:fc_whatsapp/fc_whatsapp.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:test/test.dart';

import '../discord/fake_discord.dart' as discord;
import '../discord/support.dart' show Answer, FakeSocket;
import '../signal/fake_signal.dart' as signal;
import '../slack/fake_slack.dart' as slack;
import '../telegram/fake_telegram.dart' as telegram;
import '../whatsapp/support.dart' show anaId, anaLid, anaNumber, ownId, ownLid;

/// What was said, and in which chat.
typedef _Said = ({String chat, String text});

/// "Send it to me" on each messenger, with its real adapter. The settings name
/// the owner as the page of the messenger or version 1 writes it down, which is
/// often another id than the one their chat has.
void main() {
  late _Phone phone;

  group('Signal', () {
    late signal.FakeSignal server;
    late int now;
    setUp(() async {
      now = DateTime.now().millisecondsSinceEpoch;
      server = await signal.FakeSignal.start();
      addTearDown(server.close);
      phone = await _Phone.open(
        () => const SignalChannel(),
        sent: () => [
          for (final request in server.of('/v2/send'))
            (
              chat: '${request.json.list('recipients').single}',
              text: request.json.str('message') ?? '',
            ),
        ],
        // The last request of a process that has ended would take what comes.
        onConnected: () async => server.endWait(),
      );
    });

    Future<void> connect(JsonMap people) => phone.connect({
      'url': server.url,
      'number': signal.ownNumber,
      ...people,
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

    test('knows the owner by their number', () async {
      await connect({
        'owners': [signal.friend],
        'allow_from': ['+15557654321'],
      });
      await phone.findsTheOwner(
        at: signal.friendUuid,
        owner: (text) =>
            write(text, number: signal.friend, uuid: signal.friendUuid),
        contact: (text) => write(
          text,
          number: '+15557654321',
          uuid: '33333333-3333-3333-3333-333333333333',
        ),
      );
    });

    test('knows the owner who writes to themselves', () async {
      await connect({
        'owners': [signal.ownNumber],
        'allow_from': [signal.friend],
      });
      await phone.findsTheOwner(
        at: signal.ownUuid,
        owner: (text) =>
            server.push(signal.sentElsewhere(text, timestamp: ++now)),
        contact: (text) =>
            write(text, number: signal.friend, uuid: signal.friendUuid),
      );
    });
  });

  group('WhatsApp', () {
    late FakeWhatsApp client;
    setUp(() async {
      final clients = <FakeWhatsApp>[];
      phone = await _Phone.open(
        () => WhatsAppChannel(() async {
          clients.add(client = FakeWhatsApp(account: FakeWhatsApp.sample));
          return client;
        }),
        sent: () => [
          for (final client in clients)
            for (final (:chat, :message) in client.sent)
              (chat: chat.value, text: message.text),
        ],
      );
    });

    Future<void> connect(JsonMap people) =>
        phone.connect({'account': FakeWhatsApp.sample.number, ...people});

    void ana(String text) => client.receive(
      text,
      from: anaNumber,
      aliases: {const WaChatId(anaLid)},
    );
    void ben(String text) => client.receive(text, from: '34622222222');

    for (final (name, listed) in const [
      ('the id without a number, as version 1 had it', anaLid),
      ('their number, as the page writes it', anaId),
      ('their number, as somebody types it in the file', anaNumber),
    ]) {
      test('knows the owner by $name', () async {
        await connect({
          'mode': 'number',
          'owners': [listed],
          'allow_from': ['34622222222@s.whatsapp.net'],
        });
        await phone.findsTheOwner(at: anaId, owner: ana, contact: ben);
      });
    }

    test('goes on when the number of somebody becomes known', () async {
      await connect({
        'mode': 'number',
        'owners': [anaLid],
      });
      const lid = WaChatId(anaLid);
      phone.model.says('Without a number.');
      await client.deliver(
        WaMessage(
          key: WaMessageKey(chat: lid, id: client.nextId(), sender: lid),
          at: DateTime.now().toUtc(),
          text: 'Hi',
        ),
      );
      expect(await phone.chatsWith('Without a number.'), {anaLid});
      expect(phone.ownersChat, anaLid);
      phone.model.says('With one.');
      ana('Hi again');
      expect(await phone.chatsWith('With one.'), {anaId});
      expect(phone.ownersChat, anaId);
    });

    test('with the own number only means the chat with oneself', () async {
      // From a time when the number was the one of the agent.
      await connect({
        'mode': 'self',
        'owners': [anaId, 'self', ownId],
        'allow_from': [anaId],
      });
      await phone.findsTheOwner(
        at: ownId,
        owner: (text) => client.ownerWrites(text),
        contact: ana,
      );
    });

    test('needs no list of owners with the own number', () async {
      await connect({
        'mode': 'self',
        'allow_from': [anaId],
      });
      expect(phone.ids, containsAll(['self', ownId]));
      phone.model.says('For Ana.');
      ana('Hi');
      expect(await phone.chatsWith('For Ana.'), {anaId});
      expect(phone.ownersChat, isNull);
      phone.model.says('For me.');
      await client.ownerWrites('Hi');
      expect(await phone.chatsWith('For me.'), {ownId});
      expect(phone.ownersChat, ownId);
      expect(phone.ids, contains(ownLid));
    });
  });

  test('Discord knows the owner, whose chat has an id of its own', () async {
    final server = await discord.startDiscord();
    server.rest = (request) => request.path.endsWith('/applications/@me')
        // The bot may read messages.
        ? const Answer({'id': '2000', 'flags': 1 << 18})
        : null;
    late FakeSocket socket;
    phone = await _Phone.open(
      () => server.channel,
      sent: () => [
        for (final chat in ['42', '43'])
          for (final post in server.posts(chat))
            (chat: chat, text: post.json.str('content') ?? ''),
      ],
      onConnected: () async => socket = await server.socket(),
    );
    await phone.connect(
      {
        'owners': ['7'],
        'allow_from': ['8'],
      },
      secrets: {'token': discord.token},
    );
    var number = 1;
    void write(String text, {required String chat, required String from}) =>
        server.dispatch(
          socket,
          'MESSAGE_CREATE',
          ++number,
          discord.discordMessage(
            id: '${500 + number}',
            channelId: chat,
            authorId: from,
            content: text,
            more: {'timestamp': DateTime.now().toUtc().toIso8601String()},
          ),
        );
    await phone.findsTheOwner(
      at: '42',
      owner: (text) => write(text, chat: '42', from: '7'),
      contact: (text) => write(text, chat: '43', from: '8'),
    );
  });

  test('Slack knows the owner, whose chat has an id of its own', () async {
    final server = await slack.startSlack();
    late FakeSocket socket;
    phone = await _Phone.open(
      () => server.channel,
      sent: () => [
        for (final post in server.api('chat.postMessage'))
          (
            chat: post.form['channel']!,
            text: post.form['markdown_text'] ?? post.form['text'] ?? '',
          ),
      ],
      onConnected: () async => socket = await server.socket(),
    );
    await phone.connect(
      {
        'owners': ['U7'],
        'allow_from': ['U8'],
      },
      secrets: {'bot_token': slack.botToken, 'app_token': slack.appToken},
    );
    var number = 100;
    void write(String text, {required String chat, required String from}) {
      final seconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      server.deliver(
        socket,
        slack.slackEvent(
          channel: chat,
          channelType: 'im',
          ts: '$seconds.${(++number).toString().padLeft(6, '0')}',
          user: from,
          text: text,
        ),
      );
    }

    await phone.findsTheOwner(
      at: 'D7',
      owner: (text) => write(text, chat: 'D7', from: 'U7'),
      contact: (text) => write(text, chat: 'D8', from: 'U8'),
    );
  });

  test('Telegram knows the owner by their number, never by a name', () async {
    final server = await telegram.FakeTelegram.start();
    addTearDown(server.close);
    phone = await _Phone.open(
      () => TelegramChannel(baseUrl: server.url),
      sent: () => [
        for (final call in server.of('sendMessage'))
          (
            chat: '${call.params['chat_id']}',
            text: call.params.str('text') ?? '',
          ),
      ],
    );
    var update = 0;
    void write(String text, {required int from, String? username}) =>
        server.push(
          telegram.message(
            ++update,
            text: text,
            chat: telegram.privateChat(from),
            from: telegram.user(from, username: username),
            extra: {'date': DateTime.now().millisecondsSinceEpoch ~/ 1000},
          ),
        );

    // Whoever gives up a name on Telegram leaves it to the next one who wants it.
    await phone.connect(
      {
        'owners': ['@kim', 'kim'],
        'allow_from': ['7', '8'],
      },
      secrets: {'token': telegram.token},
    );
    write('Hi', from: 8, username: 'kim');
    expect(await phone.chatsWith('ok'), {'8'});
    expect(phone.ownersChat, isNull);

    await phone.hub.configure(
      'telegram',
      settings: {
        'owners': ['7'],
      },
    );
    await phone.findsTheOwner(
      at: '7',
      owner: (text) => write(text, from: 7),
      contact: (text) => write(text, from: 8, username: 'kim'),
    );
  });
}

/// A phone with one messenger, which is connected to a server on this computer.
final class _Phone {
  _Phone._(this._phone, this._kind, this._sent, this._onConnected);

  static Future<_Phone> open(
    ChannelKind Function() kind, {
    required List<_Said> Function() sent,
    Future<void> Function()? onConnected,
  }) async {
    final phone = _Phone._(
      await TestRuntime.open(tearDown: addTearDown),
      kind,
      sent,
      onConnected,
    );
    addTearDown(phone._http.close);
    addTearDown(() => phone.hub.close());
    await phone._attach();
    return phone;
  }

  final TestRuntime _phone;
  final ServiceClient _http = ServiceClient();

  /// Makes the messenger anew: a process that starts again has no other.
  final ChannelKind Function() _kind;

  /// Everything the server was told to send.
  final List<_Said> Function() _sent;
  final Future<void> Function()? _onConnected;
  late LocalChannelHub hub;

  ScriptedModel get model => _phone.model;
  String get _id => hub.channels.single.id;

  Future<void> _attach() async {
    hub = LocalChannelHub(
      _phone.runtime,
      kinds: [_kind()],
      http: _http,
      partsWindow: const Duration(milliseconds: 5),
      patience: const Duration(milliseconds: 200),
    );
    _phone.runtime.attachChannels(hub);
    await hub.start();
  }

  Future<void> connect(
    JsonMap settings, {
    Map<String, String?> secrets = const {},
  }) async {
    await hub.configure(_id, settings: settings, secrets: secrets);
    await _connected();
  }

  Future<void> _connected() async {
    await _phone.until(() => hub.canSend(_id), limit: _limit);
    await _onConnected?.call();
  }

  /// The process ends, and starts again on what is on disk.
  Future<void> restart() async {
    final before = hub;
    await _phone.crash();
    await before.close();
    await _attach();
    await _connected();
  }

  static const Duration _limit = Duration(seconds: 25);

  /// Waits until [text] was sent. Returns the chats that got it.
  Future<Set<String>> chatsWith(String text) async {
    Set<String> chats() => {
      for (final said in _sent())
        if (said.text.contains(text)) said.chat,
    };
    await _phone.until(() => chats().isNotEmpty, limit: _limit);
    await _phone.until(() => _phone.runtime.sessions.active.isEmpty);
    return chats();
  }

  /// Everything the channel knows the owner by.
  Set<String>? get ids => hub.idsOf(_id);

  String? get ownersChat => _phone.runtime.deliveries.ownersChat(_id)?.chatId;

  /// Has the [owner] and a [contact] write, who may only write, and looks what
  /// the bare name of the messenger means then: the chat [at].
  Future<void> findsTheOwner({
    required String at,
    required void Function(String text) owner,
    required void Function(String text) contact,
  }) async {
    Future<Set<String>> answerTo(
      void Function(String text) somebody,
      String text,
    ) {
      model.says('Answer to: $text');
      somebody(text);
      return chatsWith('Answer to: $text');
    }

    await answerTo(contact, 'I may only write');
    expect(ownersChat, isNull, reason: 'the owner has not written yet');
    expect(await answerTo(owner, 'I am the owner'), {at});
    await answerTo(contact, 'I was the last one');
    expect(ownersChat, at);
    await restart();
    expect(ownersChat, at, reason: 'nobody has written since the restart');

    // From the app: what the agent is told to send, and the conversation.
    final app = await _phone.newSession();
    model
      ..calls('send_message', {'target': _id, 'message': 'Buy milk'})
      ..says('Sent.');
    final asked = await _phone.submit('Send it to me', sessionId: app.id);
    await _phone.until(() => _phone.runtime.interactions.open().isNotEmpty);
    await _phone.runtime.interactions.approve(
      _phone.runtime.interactions.open().single.id,
      ApprovalChoice.once,
      by: Principal.owner,
    );
    expect(await chatsWith('Buy milk'), {at});
    await _phone.endOf(asked);
    final outcome = await _phone.runtime.commands.run(
      app.id,
      '/handoff $_id',
      by: Principal.owner,
    );
    expect((outcome as CommandReply).isError, isFalse, reason: outcome.text);
    expect(await chatsWith('We can continue here'), {at});

    owner('/new');
    await _phone.until(
      () => _phone.runtime.sessions
          .list(SessionQuery(sources: {_id}, includeReplaced: true))
          .sessions
          .any((session) => session.endedAt != null),
      limit: _limit,
    );
    expect(ownersChat, at, reason: 'in a conversation without a message');
  }
}
