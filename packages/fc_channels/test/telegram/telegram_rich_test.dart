import 'package:fc_channels/src/adapter/channel_event.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import 'fake_telegram.dart';

/// Messages that newer clients send as blocks.
void main() {
  const team = -100500;
  late FakeTelegram server;
  late FakeLink link;

  setUp(() async {
    server = await FakeTelegram.start();
    link = FakeLink();
  });
  tearDown(() => server.close());

  JsonMap photo([String id = 'big']) => {
    'type': 'photo',
    'photo': [
      {'file_id': 'small', 'width': 90, 'height': 90},
      {'file_id': id, 'width': 900, 'height': 900, 'file_size': 4},
    ],
  };
  JsonMap paragraph(Object? text) => {'type': 'paragraph', 'text': text};
  JsonMap rich(List<Object?> blocks) => {
    'rich_message': {'blocks': blocks},
  };

  Future<List<MessageReceived>> receive(List<JsonMap> updates) async {
    updates.forEach(server.push);
    await adapterFor(server).sync(link, CancelToken());
    return link.events.cast<MessageReceived>();
  }

  Future<MessageReceived> read(
    List<Object?> blocks, {
    JsonMap? chat,
    JsonMap extra = const {},
  }) async => (await receive([
    message(1, text: null, chat: chat, extra: {...rich(blocks), ...extra}),
  ])).single;

  test('a photo with its caption', () async {
    server.files['docs/big'] = [1, 2, 3];
    final event = await read([
      {
        ...photo(),
        'caption': {'text': 'What does this sign say?'},
      },
    ]);
    expect(event.text, 'What does this sign say?');
    expect(event.files.single.name, 'photo.jpg');
    final content = await event.files.single.open(CancelToken()).first;
    expect(content, [1, 2, 3]);
  });

  test('blocks of blocks give their words in lines and their files', () async {
    final event = await read([
      paragraph([
        'Look at ',
        {'type': 'bold', 'text': 'this'},
      ]),
      {
        'type': 'collage',
        'blocks': [
          photo(),
          {
            'type': 'voice_note',
            'voice_note': {'file_id': 'said', 'duration': 2},
          },
        ],
      },
      {
        'type': 'list',
        'items': [
          {
            'label': '1.',
            'blocks': [paragraph('milk')],
          },
          {
            'label': '2.',
            'blocks': [paragraph('bread')],
          },
        ],
      },
      {
        'type': 'table',
        'cells': [
          [
            {'text': 'a'},
            {'text': 'b'},
          ],
          [
            {'text': 'c'},
            {'text': 'd'},
          ],
        ],
      },
      {
        'type': 'details',
        'summary': 'More',
        'blocks': [paragraph('one'), paragraph('two')],
      },
    ]);
    expect(
      event.text,
      'Look at this\n1. milk\n2. bread\na | b\nc | d\nMore\none\ntwo',
    );
    expect(event.files.map((file) => (file.name, file.isVoiceNote)), [
      ('photo.jpg', false),
      ('voice.ogg', true),
    ]);
  });

  test('nobody can make the phone load a hundred files', () async {
    final event = await read([for (var i = 0; i < 100; i++) photo('$i')]);
    expect(event.files, hasLength(10));
  });

  test('blocks that are nested without an end do no harm', () async {
    var block = paragraph('deep');
    for (var i = 0; i < 200; i++) {
      block = {
        'type': 'blockquote',
        'blocks': [block],
      };
    }
    expect((await read([paragraph('Hi'), block])).text, 'Hi');
  });

  test('a mention and a command in a group are for the agent', () async {
    final group = groupChat(team);
    final bot = user(999, username: 'claw_bot', isBot: true);
    final events = await receive([
      for (final (index, text) in <Object?>[
        '@claw_bot what time is it?',
        [
          'Hey ',
          {'type': 'mention', 'text': '@claw_bot', 'username': 'claw_bot'},
          ' wake up',
        ],
        [
          {'type': 'text_mention', 'text': 'Claw', 'user': bot},
          ' hi',
        ],
        '/new',
        'mail me@claw_bot.example',
        '@claw_bot_test hi',
        [
          'Write ',
          {'type': 'code', 'text': '@claw_bot'},
        ],
      ].indexed)
        message(
          index + 1,
          text: null,
          chat: group,
          extra: rich([paragraph(text)]),
        ),
    ]);
    expect(events.map((event) => (event.text, event.isForUs)), [
      ('what time is it?', true),
      ('Hey wake up', true),
      ('hi', true),
      ('/new', true),
      ('mail me@claw_bot.example', false),
      ('@claw_bot_test hi', false),
      ('Write @claw_bot', false),
    ]);
  });

  test('a forwarded one holds the words of somebody else', () async {
    final event = await read(
      [paragraph('/new'), photo()],
      extra: {
        'forward_origin': {'type': 'hidden_user', 'sender_user_name': 'Eve'},
      },
    );
    expect(event.text, isEmpty);
    expect(event.forwarded.single.text, '/new');
    expect(event.files, hasLength(1));
  });

  test('what was picked out of one is the quote', () async {
    final answered = {
      'message_id': 55,
      'date': 1,
      'chat': privateChat(7),
      'from': user(999, isBot: true),
      ...rich([paragraph('cats can fly'), paragraph('dogs cannot')]),
    };
    final events = await receive([
      message(
        1,
        text: 'true?',
        extra: {
          'reply_to_message': answered,
          'quote': {
            'text': '',
            'position': 0,
            'rich_texts': [
              [
                'cats ',
                {'type': 'bold', 'text': 'can'},
              ],
            ],
          },
        },
      ),
      message(2, text: 'true?', extra: {'reply_to_message': answered}),
    ]);
    expect(events.map((event) => event.quoted!.text), [
      'cats can',
      'cats can fly\ndogs cannot',
    ]);
  });

  test('only what somebody sent is unreadable, and only in private', () async {
    final events = await receive([
      message(1, text: null, extra: rich([])),
      message(2, text: null, extra: {'story': <String, Object?>{}}),
      message(3, text: null, extra: {'pinned_message': <String, Object?>{}}),
      message(4, text: null, extra: {'new_chat_title': 'Us'}),
      message(5, text: null, chat: groupChat(team), extra: rich([])),
      message(6, text: 'hi'),
    ]);
    expect(events.map((event) => event.isUnreadable), [true, true, false]);
  });
}
