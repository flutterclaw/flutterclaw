import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/api/same_conversation.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'api_harness.dart';

/// Programs that send the whole conversation with each request and name none.
void main() {
  late Api api;
  setUp(() async => api = await Api.start());

  JsonMap user(Object content) => {'role': 'user', 'content': content};
  JsonMap agent(Object content) => {'role': 'assistant', 'content': content};

  Future<Reply> complete(
    List<JsonMap> messages, {
    String? idempotencyKey,
    String? sessionId,
  }) async {
    final reply = await api.post(
      '/v1/chat/completions',
      {'messages': messages},
      headers: {
        'idempotency-key': ?idempotencyKey,
        'x-hermes-session-id': ?sessionId,
      },
    );
    expect(reply.status, 200, reason: reply.text);
    return reply;
  }

  /// What the model read, without the notes about time and battery.
  List<String> read() => [
    for (final message in api.phone.model.requests.last.messages)
      for (final part in message.parts)
        switch (part) {
          TextPart(:final text) => text.split('\n\n').last,
          MediaPart(:final mimeType) => mimeType,
          _ => '$part',
        },
  ];

  List<SessionRecord> sessions() =>
      api.phone.runtime.sessions.list(const SessionQuery()).sessions;

  String pixel(int seed) =>
      base64Encode([137, 80, 78, 71, 13, 10, 26, 10, seed]);

  JsonMap picture(int seed) => {
    'type': 'image_url',
    'image_url': {'url': 'data:image/png;base64,${pixel(seed)}'},
  };

  JsonMap text(String text) => {'type': 'text', 'text': text};

  group('two chats with the same first words', () {
    setUp(() async {
      api.phone.model
        ..says('Oslo: sunny')
        ..says('Lima: rain');
      await complete([user('Weather?')]);
      await complete([user('Weather?')]);
    });

    test('each go on with their own answers', () async {
      final oslo = [user('Weather?'), agent('Oslo: sunny'), user('Umbrella?')];
      final lima = [user('Weather?'), agent('Lima: rain'), user('Coat?')];
      for (var round = 0; round < 2; round++) {
        await complete(oslo);
        expect(read(), contains('Oslo: sunny'));
        expect(read(), isNot(contains('Lima: rain')));
        await complete(lima);
        expect(read(), contains('Lima: rain'));
        expect(read(), isNot(contains('Oslo: sunny')));
        oslo.addAll([agent('ok'), user('And then $round?')]);
        lima.addAll([agent('ok'), user('And then $round?')]);
      }
      expect(sessions(), hasLength(2));
    });

    test('keep their sessions after a restart', () async {
      await api.restart();
      await complete([
        user('Weather?'),
        agent('Oslo: sunny'),
        user('Umbrella?'),
      ]);
      expect(read(), ['Weather?', 'Oslo: sunny', 'Umbrella?']);
      expect(sessions(), hasLength(2));
    });

    test('an answer nobody knows is another conversation, once', () async {
      final history = [user('Weather?'), agent('Rome: fog'), user('Lamp?')];
      await complete(history);
      expect(read(), ['Weather?', 'Rome: fog', 'Lamp?']);
      await complete([...history, agent('ok'), user('Which?')]);
      expect(read(), ['Weather?', 'Rome: fog', 'Lamp?', 'ok', 'Which?']);
      expect(sessions(), hasLength(3));
    });

    test('a deleted one is forgotten, and the other goes on', () async {
      final runtime = api.phone.runtime;
      final gone = sessions().firstWhere(
        (session) => runtime.sessions
            .messages(session.id, const MessageQuery())
            .messages
            .any((message) => message.text == 'Lima: rain'),
      );
      await api.send('DELETE', '/api/sessions/${gone.id}');
      expect(
        runtime.storage.readAll('api.').toString(),
        isNot(contains(gone.id)),
      );
      await complete([user('Weather?'), agent('Oslo: sunny'), user('Hat?')]);
      expect(read(), contains('Oslo: sunny'));
      expect(sessions(), hasLength(1));
    });
  });

  test('the first answer goes on after a second one was asked for', () async {
    api.phone.model
      ..says('first')
      ..says('second');
    await complete([user('Hi'), agent('Yes'), user('Name?')]);
    await complete([user('Hi'), agent('Yes'), user('Name?')]);
    await complete([
      user('Hi'),
      agent('Yes'),
      user('Name?'),
      agent('first'),
      user('Go on'),
    ]);
    expect(read(), ['Hi', 'Yes', 'Name?', 'first', 'Go on']);
    expect(sessions(), hasLength(2));
  });

  test('a chat from before there were several goes on', () async {
    await complete([user('Hi')]);
    final storage = api.phone.runtime.storage;
    for (final key in storage.readAll('api.open.').keys) {
      storage.write(key, null);
    }
    await complete([user('Hi'), agent('ok'), user('Go on')]);
    expect(sessions(), hasLength(1));
  });

  test('two chats that begin at the same moment do not share one', () async {
    final gate = api.phone.model.waits(then: 'one');
    final first = complete([user('Hi')]);
    await gate.reached;
    final second = complete([user('Hi')]);
    gate.open();
    await Future.wait([first, second]);
    await Future.wait([
      complete([user('Hello')]),
      complete([user('Hello')]),
    ]);
    expect(sessions().map((session) => session.messageCount), [2, 2, 2, 2]);
  });

  test('a request sent twice at the same moment is one turn', () async {
    final body = [user('Hi'), agent('Yes'), user('Again')];
    await Future.wait([
      complete(body, idempotencyKey: 'same'),
      complete(body, idempotencyKey: 'same'),
    ]);
    expect(api.phone.model.requests, hasLength(1));
    expect(sessions().single.messageCount, 4);
  });

  test('the part that came before a stop goes on', () async {
    api.phone.model.hangs(first: 'Once upon a time');
    final reader = await api.stream(
      'POST',
      '/v1/chat/completions',
      body: {
        'messages': [user('Tell a story')],
        'stream': true,
      },
    );
    await reader.until((reader) => reader.raw.toString().contains('Once'));
    await reader.cancel();
    final running = sessions().single.id;
    await api.phone.until(
      () => api.phone.runtime.sessions
          .snapshot(running, messageLimit: 0)
          .pending
          .isEmpty,
    );
    await complete([user('Tell a story'), agent('Once upon'), user('Go on')]);
    expect(sessions(), hasLength(1));
  });

  test('a picture of an earlier message comes along', () async {
    api.phone.model
      ..says('A rose')
      ..says('Red')
      ..says('Five');
    final plant = user([text('What plant?'), picture(1)]);
    await complete([plant]);
    await complete([plant, agent('A rose'), user('Colour?')]);
    expect(sessions(), hasLength(1));
    await complete([plant, agent('A rose'), user('How many petals?')]);
    expect(read(), ['image/png', 'What plant?', 'A rose', 'How many petals?']);
    expect(sessions(), hasLength(2));
  });

  test('a session with a name begins with the pictures too', () async {
    await complete([
      user([text('What plant?'), picture(1)]),
      agent('A rose'),
      user('How many petals?'),
    ], sessionId: 'garden');
    expect(read(), ['image/png', 'What plant?', 'A rose', 'How many petals?']);
  });

  test('a chat that begins with only a picture goes on', () async {
    final plant = user([picture(1)]);
    final history = [plant, agent('A rose'), user('Colour?')];
    await complete(history);
    expect(read(), ['image/png', 'A rose', 'Colour?']);
    await complete([...history, agent('ok'), user('Sure?')]);
    expect(sessions(), hasLength(1));
  });

  test('of many pictures the newest come along', () async {
    final history = [
      user([text('first'), picture(0)]),
      agent('ok'),
      user([text('many'), for (var i = 1; i <= 20; i++) picture(i)]),
      agent('See ![a](data:image/png;base64,${pixel(9)}) here'),
      user('Compare'),
    ];
    await complete(history);
    expect(read().where((part) => part == 'image/png'), hasLength(20));
    expect(read().first, 'first\n[picture]');
    expect(read(), contains('See [picture] here'));
    await complete([...history, agent('ok'), user('Sure?')]);
    expect(sessions(), hasLength(1));
  });

  test('what programs do to an answer makes no other of it', () async {
    const answer =
        'Look at **this** [page](https://example.org/a):\n\n'
        '1. First\n2. Second\n\n```dart\nprint(1);\n```\nDon\'t "worry".';
    for (final sent in [
      answer.trim().toUpperCase(),
      '<details type="reasoning"><summary>Thought</summary>Hm</details>$answer',
      '<p>Look at <strong>this</strong> <a href="https://example.org/a">page'
          '</a>:</p><ol><li>First</li><li>Second</li></ol>'
          '<pre><code class="dart">print(1);</code></pre>'
          '<p>Don&#39;t &quot;worry&quot;.</p>',
      '$answer\n\n![chart](data:image/png;base64,AAAA)',
    ]) {
      expect(lettersOf(sent), lettersOf(answer));
    }
    expect(lettersOf('Oslo: 21'), isNot(lettersOf('Oslo: 25')));
    expect(lettersOf('<think>' * 3), isEmpty);
  });
}
