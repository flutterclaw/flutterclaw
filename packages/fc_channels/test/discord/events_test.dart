import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_channels/src/adapter/channel_event.dart';
import 'package:fc_channels/src/adapter/service_client.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import 'fake_discord.dart';
import 'support.dart';

void main() {
  late FakeDiscord discord;
  late RecordingLink link;
  late ChannelAdapter adapter;
  late FakeSocket socket;
  var number = 1;

  setUp(() async {
    discord = await startDiscord();
    link = RecordingLink();
    adapter = discord.channel.open(setupWith({'token': token}));
    number = 1;
    Running(adapter, link);
    socket = await discord.socket();
    await link.onConnected;
  });

  void dispatch(String type, JsonMap data) =>
      discord.dispatch(socket, type, ++number, data);

  /// A server with a text channel, a thread in it and the bot's role.
  void joinGuild() => dispatch('GUILD_CREATE', {
    'id': '900',
    'channels': [
      {'id': '42', 'type': 0, 'name': 'general'},
    ],
    'threads': [
      {'id': '43', 'type': 11, 'name': 'plans', 'parent_id': '42'},
    ],
    'roles': [
      {'id': '900', 'name': '@everyone'},
      {
        'id': '66',
        'name': 'claw',
        'tags': {'bot_id': botId},
      },
    ],
  });

  Future<MessageReceived> receive(JsonMap message) async {
    final index = link.events.length;
    dispatch('MESSAGE_CREATE', message);
    return await link.event(index) as MessageReceived;
  }

  test('a direct message is for the bot', () async {
    final event = await receive(discordMessage(content: '/new'));

    expect(event.id, '500');
    expect(event.messageId, '500');
    expect(event.chat.id, '42');
    expect(event.chat.kind, ChatKind.direct);
    expect(event.chat.threadId, isNull);
    expect(event.sender.id, '7');
    expect(event.sender.name, 'Ada');
    expect(event.sender.handle, 'ada');
    expect(event.sender.isBot, isFalse);
    expect(event.text, '/new');
    expect(event.isForUs, isTrue);
    expect(event.at, DateTime.utc(2027, 1, 4, 9));
  });

  test('what the bot wrote and notices are not events', () async {
    dispatch('MESSAGE_CREATE', discordMessage(id: '1', authorId: botId));
    dispatch('MESSAGE_CREATE', discordMessage(id: '2', more: {'type': 7}));

    final event = await receive(discordMessage(id: '3'));

    expect(event.id, '3');
    expect(link.events, hasLength(1));
  });

  test('server messages are for us only when they address the bot', () async {
    joinGuild();

    final plain = await receive(
      discordMessage(id: '1', guildId: '900', content: 'lunch?'),
    );
    final mentioned = await receive(
      discordMessage(
        id: '2',
        guildId: '900',
        content: '<@$botId> and <@8> what <@!$botId> now',
        mentions: [
          {'id': botId, 'username': 'claw'},
          {'id': '8', 'username': 'grace'},
        ],
      ),
    );
    final byRole = await receive(
      discordMessage(
        id: '3',
        guildId: '900',
        content: '<@&66> status',
        mentionRoles: ['66'],
      ),
    );
    final everyone = await receive(
      discordMessage(
        id: '4',
        guildId: '900',
        content: '@everyone hi',
        more: {'mention_everyone': true},
      ),
    );

    expect(plain.isForUs, isFalse);
    expect(plain.chat.kind, ChatKind.group);
    expect(plain.chat.title, '#general');
    expect(mentioned.isForUs, isTrue);
    expect(mentioned.text, 'and @grace what  now');
    expect(byRole.isForUs, isTrue);
    expect(byRole.text, 'status');
    expect(everyone.isForUs, isFalse);
  });

  test('a reply to the bot is for us and quotes it', () async {
    joinGuild();

    final event = await receive(
      discordMessage(
        guildId: '900',
        content: 'and tomorrow?',
        referenced: {
          'id': '400',
          'content': 'Sunny today',
          'author': {'id': botId, 'username': 'claw'},
        },
      ),
    );

    expect(event.isForUs, isTrue);
    expect(event.quoted!.id, '400');
    expect(event.quoted!.text, 'Sunny today');
    expect(event.quoted!.isOurs, isTrue);
  });

  test('a reply has the files and the card of what it answers', () async {
    Future<QuotedMessage> quoted(String id, JsonMap more) async =>
        (await receive(
          discordMessage(
            id: id,
            content: 'What is this?',
            referenced: {
              'id': '400',
              'channel_id': '42',
              'content': '',
              'author': {'id': '8', 'username': 'monitor'},
              ...more,
            },
          ),
        )).quoted!;
    const dog = {
      'id': '31',
      'filename': 'dog.jpg',
      'content_type': 'image/jpeg',
      'size': 4,
      'url': 'https://cdn.example/dog.jpg',
    };
    const card = {
      'title': 'Server down',
      'description': 'web-1',
      'fields': [
        {'name': 'Since', 'value': '10:02'},
      ],
    };
    const me = {'id': '7', 'username': 'ada'};

    final photo = await quoted('1', {
      'attachments': [dog],
    });
    expect(photo.files.single.name, 'dog.jpg');
    expect(photo.isBySender, isFalse);

    final alert = await quoted('2', {
      'embeds': [card],
    });
    expect(alert.text, 'Server down\nweb-1\nSince: 10:02');

    // The card below a link of the sender shows the words of the page.
    final own = await quoted('3', {
      'author': me,
      'content': 'https://example.org',
      'embeds': [card],
    });
    expect(own.text, 'https://example.org');
    expect(own.isBySender, isTrue);

    final passedOn = await quoted('4', {
      'author': me,
      'message_reference': {'type': 1, 'message_id': '9'},
      'message_snapshots': [
        {
          'message': {
            'content': 'Look',
            'attachments': [dog],
          },
        },
      ],
    });
    expect(passedOn.text, 'Look');
    expect(passedOn.files.single.name, 'dog.jpg');
    expect(passedOn.isBySender, isFalse);
  });

  test('a thread is a conversation of its own in its channel', () async {
    joinGuild();

    final event = await receive(
      discordMessage(channelId: '43', guildId: '900'),
    );

    expect(event.chat.id, '42');
    expect(event.chat.threadId, '43');
    expect(event.chat.title, 'plans');
    // Version 1 took everything for a private chat.
    final before = event.chat.formerly.single;
    expect(
      (before.id, before.kind, before.threadId),
      ('43', ChatKind.direct, null),
    );
  });

  test('says which chats are private, and only what Discord knows', () async {
    joinGuild();
    await receive(discordMessage());
    var isDown = false;
    discord.rest = (request) => switch (request.path) {
      _ when isDown => const Answer({'message': 'Try later'}, status: 503),
      '/api/channels/9001' => const Answer({'type': 1}),
      '/api/channels/9002' => const Answer({'type': 3}),
      '/api/channels/77' => const Answer({'type': 11, 'parent_id': '42'}),
      _ => const Answer({'message': 'Unknown Channel'}, status: 404),
    };
    Future<bool> isPrivate(String id) =>
        (adapter as KnowsChats).isPrivate(id, cancel: CancelToken());
    expect(
      [
        for (final id in ['9001', '9002', '77', '43', 'gone'])
          await isPrivate(id),
      ],
      [true, true, false, false, false],
    );
    expect(discord.calls('GET', '/api/channels/43'), isEmpty);
    isDown = true;
    await expectLater(isPrivate('9003'), throwsA(isA<ChannelProblem>()));
    expect(await isPrivate('9001'), isTrue);
  });

  test('asks about a thread no event described, once', () async {
    discord.rest = (request) => request.path == '/api/channels/77'
        ? const Answer({'type': 11, 'parent_id': '42', 'name': 'old'})
        : null;

    final first = await receive(
      discordMessage(id: '1', channelId: '77', guildId: '900'),
    );
    final second = await receive(
      discordMessage(id: '2', channelId: '77', guildId: '900'),
    );

    expect([first.chat.id, second.chat.threadId], ['42', '77']);
    expect(discord.calls('GET', '/api/channels/77'), hasLength(1));
  });

  test('messages keep their order while a channel is asked about', () async {
    dispatch(
      'MESSAGE_CREATE',
      discordMessage(id: '1', channelId: '77', guildId: '900'),
    );
    dispatch('MESSAGE_CREATE', discordMessage(id: '2'));

    await link.event(1);

    expect(link.events.map((it) => it.id), ['1', '2']);
  });

  test('a message with nothing in it is not an event', () async {
    dispatch(
      'MESSAGE_CREATE',
      discordMessage(id: '1', guildId: '900', content: ''),
    );

    final event = await receive(discordMessage(id: '2'));

    expect(event.id, '2');
    expect(link.events, hasLength(1));
  });

  test('says when Discord keeps the text back, and when no longer', () async {
    link.limits.clear();
    // Neither a poll nor a message that names the bot proves anything.
    dispatch(
      'MESSAGE_CREATE',
      discordMessage(
        id: '1',
        guildId: '900',
        content: '',
        more: {
          'poll': {'question': <String, Object?>{}},
        },
      ),
    );
    await receive(discordMessage(id: '2'));
    expect(link.limits, isEmpty);

    dispatch(
      'MESSAGE_CREATE',
      discordMessage(id: '3', guildId: '900', content: ''),
    );
    dispatch('MESSAGE_CREATE', discordMessage(id: '4'));
    await link.event(1);
    final problem = link.limits.single!;
    expect(problem.fault, ChannelFault.messageContentIntent);
    expect(problem.details.single, startsWith('https://discord.com/'));

    dispatch('MESSAGE_CREATE', discordMessage(id: '5', guildId: '900'));
    await link.event(2);
    expect(link.limits.last, isNull);
  });

  test('attachments are read on demand', () async {
    discord.rest = (request) =>
        request.path == '/files/a.ogg' ? const Answer([1, 2, 3]) : null;

    final event = await receive(
      discordMessage(
        content: '',
        attachments: [
          {
            'id': '1',
            'filename': 'a.ogg',
            'content_type': 'audio/ogg',
            'size': 3,
            'url': '${discord.http}/files/a.ogg',
          },
        ],
        more: {'flags': 1 << 13},
      ),
    );
    final file = event.files.single;

    expect(discord.calls('GET', '/files/a.ogg'), isEmpty);
    expect(file.name, 'a.ogg');
    expect(file.mimeType, 'audio/ogg');
    expect(file.bytes, 3);
    expect(file.isVoiceNote, isTrue);
    expect(await file.open(CancelToken()).expand((it) => it).toList(), [
      1,
      2,
      3,
    ]);
    expect(
      discord.calls('GET', '/files/a.ogg').single.headers,
      isNot(contains('authorization')),
    );
  });

  for (final (name, query) in [
    ('that expired', '?ex=1000&hm=a'),
    ('that stopped working', '?hm=a'),
  ]) {
    test('a signed address $name is read again from the message', () async {
      discord.rest = (request) {
        if (request.path == '/files/stale') {
          return const Answer('gone', status: 404);
        }
        if (request.path == '/files/fresh') return const Answer([9]);
        if (request.path == '/api/channels/42/messages/500') {
          return Answer({
            'attachments': [
              {'id': '1', 'url': '${discord.http}/files/fresh'},
            ],
          });
        }
        return null;
      };
      final event = await receive(
        discordMessage(
          attachments: [
            {
              'id': '1',
              'filename': 'x',
              'url': '${discord.http}/files/stale$query',
            },
          ],
        ),
      );

      final bytes = await event.files.single
          .open(CancelToken())
          .expand((it) => it)
          .toList();

      expect(bytes, [9]);
    });
  }

  test('a forwarded message brings its content', () async {
    final event = await receive(
      discordMessage(
        content: '',
        more: {
          'message_reference': {'type': 1, 'message_id': '1'},
          'message_snapshots': [
            {
              'message': {'content': 'the plan'},
            },
          ],
        },
      ),
    );

    // The words are not those of the person who sent it.
    expect(event.text, isEmpty);
    expect(event.forwarded.single.text, 'the plan');
    expect(event.shownText, '[Forwarded message]\nthe plan');
  });

  test('an attachment without an address is read from the message', () async {
    discord.rest = (request) => request.path == '/api/channels/42/messages/500'
        ? const Answer({
            'attachments': [
              {'id': '1', 'url': 'http://[broken'},
            ],
          })
        : null;
    final event = await receive(
      discordMessage(
        attachments: [
          {'id': '1', 'filename': 'x'},
        ],
      ),
    );

    await expectLater(
      event.files.single.open(CancelToken()).drain<void>(),
      throwsA(isA<ServiceUnreachable>()),
    );
  });
}
