import 'dart:convert';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'legacy_home.dart';
import 'support.dart';

/// The smallest PNG there is.
const String _png =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGA'
    'WjR9awAAAABJRU5ErkJggg==';

void main() {
  late UpdatedPhone phone;
  late LegacyHome old;

  setUp(() {
    phone = UpdatedPhone();
    old = phone.legacy;
    old.config(const {});
  });

  test('a chat keeps its order, times, title, settings and place', () async {
    final first = old.transcript('webchat:default', at: DateTime.utc(2026, 3));
    first
      ..user('Hello')
      ..assistant('Hi! What can I do?')
      ..user('Nothing');
    final second = old.transcript(
      'webchat:default_fork_1772323200000',
      at: DateTime.utc(2026, 4),
    )..user('Later');
    old.index([
      first.entry('webchat:default', title: 'Greetings', thinking: 'high'),
      second.entry('webchat:default_fork_1772323200000'),
    ]);

    final runtime = await phone.update();

    final sessions = runtime.sessions.list(const SessionQuery()).sessions;
    expect(sessions.map((it) => it.title), [null, 'Greetings']);
    final greeting = sessions.last;
    expect(greeting.source, SessionSource.app);
    expect(greeting.agentId, 'default');
    expect(greeting.effort, ReasoningEffort.high);
    expect(greeting.startedAt, DateTime.utc(2026, 3));
    expect(greeting.messageCount, 3);
    expect(greeting.preview, 'Nothing');
    expect(greeting.isUnread, isFalse);
    expect(sessions.first.isUnread, isFalse);
    expect(transcriptOf(runtime, greeting.id), [
      'user: Hello',
      'assistant: Hi! What can I do?',
      'user: Nothing',
    ]);
    expect(
      runtime.sessions
          .messages(greeting.id, const MessageQuery())
          .messages
          .map((message) => message.at),
      [
        for (final seconds in [10, 20, 30])
          DateTime.utc(2026, 3).add(Duration(seconds: seconds)),
      ],
    );
  });

  test(
    'a tool call has its result, and one without a result is fine',
    () async {
      old.transcript('webchat:default')
        ..user('What is in it?')
        ..call('c1', 'read_file', {'path': 'a.txt'}, 'milk')
        ..message(
          'assistant',
          'Another moment',
          toolCalls: [
            {
              'id': 'c2',
              'type': 'function',
              'function': {'name': 'web_fetch', 'arguments': '{"url":'},
            },
          ],
        );
      final runtime = await phone.update();
      phone.model.says('Milk.');
      final session = sessionsOf(runtime).single;
      final messages = runtime.sessions
          .messages(session.id, const MessageQuery())
          .messages;
      expect(messages[1].toolCalls.single.name, 'read_file');
      expect(messages[1].toolCalls.single.argumentsJson, '{"path":"a.txt"}');
      expect(messages[2].toolCallId, 'c1');
      expect(messages[2].toolName, 'read_file');

      await ask(runtime, session.id, 'And now?');
      final request = phone.model.requests.single.messages;
      expect(request.map((message) => message.role), [
        LlmRole.user,
        LlmRole.assistant,
        LlmRole.tool,
        LlmRole.assistant,
        LlmRole.tool,
        LlmRole.user,
      ]);
      expect(jsonEncode(textsOf(request)), contains('milk'));
    },
  );

  test('pictures and documents are files now, each stored once', () async {
    final text = base64.encode(utf8.encode('a plan'));
    old.transcript('webchat:default')
      ..user([
        {'type': 'image', 'data': _png, 'mimeType': 'image/png'},
        {'type': 'text', 'text': 'Look'},
      ])
      ..user([
        {
          'type': 'document',
          'data': text,
          'mimeType': 'text/plain',
          'fileName': '../plan.txt',
        },
      ])
      ..call(
        'c1',
        'ui_screenshot',
        const {},
        jsonEncode({
          'type': 'image',
          'data': _png,
          'mimeType': 'image/png',
          'note': 'The screen',
        }),
      )
      ..user([
        {'type': 'image', 'data': 'not base64!', 'mimeType': 'image/png'},
        {'type': 'text', 'text': 'Broken'},
      ]);
    final report = await phone.migrate();
    final runtime = await phone.open();
    final messages = runtime.sessions
        .messages(sessionsOf(runtime).single.id, const MessageQuery())
        .messages;
    final picture = messages.first.media.single;
    expect(messages.first.text, 'Look');
    expect(picture.mimeType, 'image/png');
    expect(
      await runtime.media.open(picture.blob).expand((it) => it).toList(),
      base64.decode(_png),
    );
    expect(messages[1].media.single.name, 'plan.txt');
    expect(messages[3].text, 'The screen');
    expect(messages[3].media.single.blob.sha256, picture.blob.sha256);
    expect(messages.last.text, 'Broken');
    expect(messages.last.media, isEmpty);
    expect(report!.counts.attachments, 2);
    expect(
      noticesOf(report, MigrationNoticeKind.attachmentsDamaged).single.values,
      containsPair('count', 1),
    );
  });

  test('a large picture in the middle of a line is taken out of it', () async {
    final bytes = List.generate(3 * 1024 * 1024 + 1, (i) => i * 7 % 251);
    old.transcript('webchat:default')
      ..user([
        {
          'type': 'document',
          'data': base64.encode(bytes),
          'mimeType': 'application/octet-stream',
          'fileName': 'data.bin',
        },
        {'type': 'text', 'text': 'x' * 100000},
      ])
      ..call(
        'c1',
        'ui_screenshot',
        const {},
        jsonEncode({
          'type': 'image',
          'data': base64.encode(bytes),
          'mimeType': 'image/jpeg',
        }),
      );
    final runtime = await phone.update();
    final messages = runtime.sessions
        .messages(sessionsOf(runtime).single.id, const MessageQuery())
        .messages;
    expect(messages.first.text, 'x' * 100000);
    expect(
      await runtime.media
          .open(messages.first.media.single.blob)
          .expand((it) => it)
          .toList(),
      bytes,
    );
    expect(messages.last.media.single.blob.bytes, bytes.length);
  });

  test('the search finds old messages', () async {
    old.transcript('webchat:default')
      ..user('Where is the marmalade?')
      ..assistant('Behind the 砂糖菓子 in the cupboard.');
    final runtime = await phone.update();
    final session = sessionsOf(runtime).single.id;
    for (final word in ['marmal*', 'marmalade', '砂糖菓子']) {
      expect(runtime.sessions.search(word).map((hit) => hit.session.id), [
        session,
      ], reason: word);
    }
  });

  test('damaged lines cost only themselves', () async {
    final chat = old.transcript('webchat:default')..user('One');
    chat
      ..raw('{"type":"message","id":"x","role":"us')
      ..assistant('after a crash')
      ..raw('not json\n[1,2]\n\n   \n"text"\n\u0000\u0000\u0000\n')
      ..raw('{"id":"no-type","timestamp":1.5,"content":{"type":"text"}}\n')
      ..raw('{"type":"message","role":7,"content":[1,null,{"type":5}]}\n')
      ..raw('{"type":"message","role":"assistant","toolCalls":["x",{}]}\n')
      ..raw('{"type":"rewind"}\n{"type":"compaction"}\n')
      ..user('Last')
      ..raw('{"type":"message","id":"y');
    final report = await phone.migrate();
    final runtime = await phone.open();
    final texts = transcriptOf(runtime, sessionsOf(runtime).single.id);
    expect(texts.first, 'user: One');
    expect(texts[1], 'assistant: after a crash');
    expect(texts.last, 'user: Last');
    final damage = noticesOf(report!, MigrationNoticeKind.chatDamaged).single;
    expect(damage.values['session'], sessionsOf(runtime).single.id);
    expect(damage.values['saved'], report.counts.messages);
    expect(damage.values['lost'], 6);
  });

  test(
    'a message behind half of another one is there with its parts',
    () async {
      const half = '{"type":"message","id":"x","role":"us';
      old.transcript('webchat:default')
        ..raw(half)
        ..user([
          {'type': 'image', 'data': 'iVBORw0KGgo=', 'mimeType': 'image/png'},
          {'type': 'text', 'text': 'Look'},
        ])
        ..raw(half)
        ..call('c1', 'read_file', {'path': 'a'}, 'text of a');
      final runtime = await phone.update();
      final messages = runtime.sessions
          .messages(sessionsOf(runtime).single.id, const MessageQuery())
          .messages;
      expect(messages.map((message) => message.role), [
        'user',
        'assistant',
        'tool',
      ]);
      expect(messages.first.text, 'Look');
      expect(messages.first.media.single.mimeType, 'image/png');
      expect(messages[1].toolCalls.single.id, 'c1');
    },
  );

  test('chats that fell off the list are there', () async {
    old
      ..transcript('webchat:default', id: 'purged').user('Months ago')
      ..write('${LegacyHome.sessions}/sessions.json', '{"broken')
      ..transcript('', id: 'headless', hasHeader: false).user('No header')
      ..transcript('webchat:default', id: 'empty');
    final report = await phone.migrate();
    final runtime = await phone.open();
    expect(sessionsOf(runtime).map((it) => it.preview).toSet(), {
      'Months ago',
      'No header',
    });
    expect(
      noticesOf(report!, MigrationNoticeKind.fileUnreadable).single.values,
      {'file': '${LegacyHome.sessions}/sessions.json'},
    );
  });

  test('a listed chat without its file is reported', () async {
    final gone = old.transcript('webchat:default')..user('Hi');
    final entry = gone.entry('webchat:default');
    old.index([
      entry,
      {...entry, 'key': 'telegram:9', 'sessionId': 'gone'},
    ]);
    final report = await phone.migrate();
    expect(noticesOf(report!, MigrationNoticeKind.chatsMissing).single.values, {
      'count': 1,
    });
  });

  test('the next message in a channel continues its chat', () async {
    old
      ..transcript(
        'telegram:77',
        id: 'before',
        at: DateTime.utc(2026, 2),
      ).user('Old one')
      ..transcript(
        'telegram:77',
        id: 'now',
        at: DateTime.utc(2026, 3),
      ).user('Current one')
      ..transcript('telegram:-100', at: DateTime.utc(2026, 4)).user('Group')
      ..transcript('whatsapp:1@g.us', at: DateTime.utc(2026, 5)).user('Wa');
    final runtime = await phone.update();
    final live = runtime.sessions.findByKey(
      'agent:default:telegram:direct:77',
    )!;
    expect(live.preview, 'Current one');
    expect(live.chatId, '77');
    expect(live.source, 'telegram');
    expect(
      runtime.sessions.findByKey('agent:default:telegram:group:-100')!.chatType,
      'group',
    );
    // The conversation before a reset leads to the present one.
    final before = runtime.sessions.search('"Old one"').single.session;
    expect(before.endedAt, isNotNull);
    expect(runtime.sessions.resolve(before.id), live.id);
    expect(sessionsOf(runtime), hasLength(3));
  });

  test('messages of the app itself do not look like the user', () async {
    old.transcript('webchat:default')
      ..message('system', '[Previous conversation summary]\nThey met.')
      ..user('Go on')
      ..user('[Auto-continuing (1/3). Resume the task.]')
      ..assistant('Going');
    final runtime = await phone.update();
    expect(transcriptOf(runtime, sessionsOf(runtime).single.id), [
      'compaction: They met.',
      'user: Go on',
      'assistant: Going',
    ]);
  });

  test('the first versions had one file for each chat', () async {
    old.writeJson('${LegacyHome.sessions}/webchat_default.json', {
      'key': 'webchat:default',
      'channelType': 'webchat',
      'chatId': 'default',
      'totalTokens': 10,
      'lastActivity': legacyIso(DateTime.utc(2026, 1, 2)),
      'messages': [
        {'role': 'user', 'content': 'Hi'},
        {
          'role': 'assistant',
          'content': '',
          'tool_calls': [
            {
              'id': 'c',
              'type': 'function',
              'function': {'name': 'list_dir', 'arguments': '{}'},
            },
          ],
        },
        {'role': 'tool', 'content': 'a.txt', 'tool_call_id': 'c'},
      ],
    });
    final runtime = await phone.update();
    final session = sessionsOf(runtime).single;
    final messages = runtime.sessions
        .messages(session.id, const MessageQuery())
        .messages;
    expect(messages.map((it) => it.role), ['user', 'assistant', 'tool']);
    expect(messages.last.toolName, 'list_dir');
    expect(session.lastActivityAt, DateTime.utc(2026, 1, 2));
  });

  test('a time from the future does not stay on top for ever', () async {
    final chat = old.transcript('webchat:default', at: DateTime.utc(2090))
      ..user('Hi');
    old.index([chat.entry('webchat:default')]);
    final runtime = await phone.update();
    expect(sessionsOf(runtime).single.lastActivityAt, updateTime);
  });
}
