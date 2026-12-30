import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import 'support/moved_phone.dart';

/// What 2.0.0 took for something else among the conversations of version 1.
void main() {
  const everybody = {'dm_policy': 'open', 'allow_from': <String>[]};
  const asked = {'dm_policy': 'ask', 'allow_from': null};

  /// What 2.0.0 made of these files of version 1.
  const ids = {
    'session-2': '20261121_000000_5d906140',
    'session-6': '20261125_000000_977ee55f',
    'session-7': '20261126_000000_cef8bce5',
    'session-8': '20261127_000000_50d71bf2',
  };
  late MovedPhone phone;
  setUp(() => phone = MovedPhone('moved'));

  File fileOf(String name) =>
      File('${phone.old.path}/workspace/sessions/$name');

  /// Where the results of a routine go after the rest has moved.
  Future<String> morning() async =>
      (await phone.contents()).routines['morning']!;

  /// The conversation of [file], as it is in the home.
  JsonMap chatOf(String file) {
    final row = phone.inHome(
      'SELECT source, session_key, chat_id, chat_type FROM sessions '
      'WHERE id = ?',
      [ids[file]],
    );
    return {...row.single};
  }

  const helper = {
    'source': 'subagent',
    'session_key': null,
    'chat_id': null,
    'chat_type': null,
  };

  /// Version 1 called the conversation of [file] by the [key], and 2.0.0 took it
  /// for one of the user in the app.
  void wasNamed(String file, String key, {required String channelType}) {
    nameConversation(phone.old, file, key, channelType: channelType);
    phone.inHome(
      "UPDATE sessions SET source = 'gui', session_key = NULL, chat_id = NULL, "
      'chat_type = NULL WHERE id = ?',
      [ids[file]],
    );
  }

  /// Somebody had written [text] last in the conversation of [file].
  void hadSaid(String file, String text) => fileOf('$file.jsonl')
      .writeAsStringSync(
        '${jsonEncode({
          'type': 'message', 'id': 'last', 'timestamp': 1795737610000, //
          'role': 'user', 'content': text,
        })}\n',
        mode: FileMode.append,
      );

  group('a task that /bg started in a messenger', () {
    const chats = ['100', '100_bg_1772323200000'];

    test('does not keep the results of routines away', () async {
      phone.hadOnly('telegram', then: {}, now: {}, chats: chats);
      await phone.moveRest();
      expect(await morning(), endsWith('| telegram'));
      expect(chatOf('session-6'), helper);
      expect(chatOf('session-2')['chat_id'], '100');
    });

    test('is not a second person where everybody could write', () async {
      phone.hadOnly('telegram', then: everybody, now: asked, chats: chats);
      await phone.moveRest();
      final telegram = phone.settings.object('channels')!.object('telegram')!;
      expect(telegram['allow_from'], ['100']);
      expect(phone.stored('app.channels.telegram.old_people'), isNull);
    });

    test('is a chat of the app where the user has gone on with it', () async {
      phone
        ..hadOnly('telegram', then: {}, now: {}, chats: chats)
        ..inHome(
          'UPDATE sessions SET last_activity_at = 1796990000 WHERE chat_id = ?',
          [chats.last],
        );
      await phone.moveRest();
      expect(chatOf('session-6'), {...helper, 'source': 'gui'});
    });
  });

  group('/new as the last thing in a messenger', () {
    /// The conversation before it is not on the list any more.
    void wasStartedAnew() {
      phone.hadOnly('telegram', then: {}, now: {}, chats: ['100']);
      final list = fileOf('sessions.json');
      list.writeAsStringSync(
        list.readAsStringSync().replaceAll('"session-2"', '"after"'),
      );
      fileOf('after.jsonl').writeAsStringSync(
        '${jsonEncode({
          'type': 'session', 'id': 'after', 'timestamp': 1795737600000, //
          'channelType': 'telegram', 'chatId': '100',
          'sessionKey': 'telegram:100',
        })}\n',
      );
    }

    test('results go on arriving there', () async {
      wasStartedAnew();
      await phone.moveRest();
      expect(await morning(), endsWith('| telegram'));
    });

    test('but not in a chat that the user has deleted since', () async {
      wasStartedAnew();
      hadSaid('after', 'Hello');
      await phone.moveRest();
      expect(await morning(), endsWith('| null'));
    });
  });

  test('a program goes on in the conversation it named', () async {
    wasNamed('session-6', 'n8n-orders', channelType: 'webhook');
    wasNamed('session-7', 'shop/orders', channelType: 'webhook');
    await phone.moveRest();
    for (final (file, name) in [
      ('session-6', 'n8n-orders'),
      ('session-7', 'shop/orders'),
      ('session-8', 'webhook:garden'),
    ]) {
      expect(phone.stored('app.api.alias.\ndefault\n$name'), ids[file]);
      expect(chatOf(file)['source'], 'api_server');
    }
  });

  group('a conversation that a program named like a chat on Telegram', () {
    Object? of(String setting) =>
        phone.settings.object('channels')!.object('telegram')![setting];

    /// Everybody could write to version 1, in which a program was the first in
    /// the chat [byProgram].
    void hadTwo({required String byProgram, JsonMap now = asked}) {
      const chats = {'100': 'session-2', '4711': 'session-6'};
      phone.hadOnly(
        'telegram',
        then: everybody,
        now: now,
        chats: [...chats.keys],
      );
      nameConversation(
        phone.old,
        chats[byProgram]!,
        'telegram:$byProgram',
        channelType: 'webhook',
      );
    }

    test('goes on for the program, and is no second person', () async {
      // The user has opened it to everybody again.
      hadTwo(byProgram: '4711', now: {...asked, 'dm_policy': 'open'});
      // The one before it was started anew, and is gone from the home.
      fileOf('before.jsonl').writeAsStringSync(
        '${jsonEncode({
          'type': 'session', 'id': 'before', 'timestamp': 1795000000000, //
          'channelType': 'webhook', 'chatId': 'default',
          'sessionKey': 'telegram:4711',
        })}\n',
      );
      hadSaid('before', 'Two loaves');
      await phone.moveRest();
      expect(of('allow_from'), ['100']);
      expect(phone.stored('app.channels.telegram.old_people'), isNull);
      expect(await morning(), endsWith('| telegram'));
      expect(
        phone.stored('app.api.alias.\ndefault\ntelegram:4711'),
        ids['session-6'],
      );
      expect(chatOf('session-6')['chat_id'], '4711');
      expect(phone.stored('app.api.alias.\ndefault\ntelegram:100'), isNull);
    });

    test('lets nobody else pass for the user who was there too', () async {
      hadTwo(byProgram: '100');
      // Version 1 joined messages that waited for an answer.
      hadSaid('session-2', 'Two loaves\n\n/start');
      await phone.moveRest();
      expect(of('allow_from'), isNull);
      expect(
        tryDecodeJsonObject(phone.stored('app.channels.telegram.old_people')),
        containsPair('people', unorderedEquals(['100', '4711'])),
      );
      expect(await morning(), endsWith('| null'));
    });
  });

  test('what an agent gave another to do leaves the chats', () async {
    wasNamed('session-6', 'agent:a2:1f2e3d4c', channelType: 'system');
    wasNamed('session-7', 'agent:a2:5a6b7c8d', channelType: 'system');
    // Somebody has gone on with this one.
    phone.inHome(
      'UPDATE sessions SET last_activity_at = 1796990000 WHERE id = ?',
      [ids['session-7']],
    );
    await phone.moveRest();
    expect(chatOf('session-6'), helper);
    expect(chatOf('session-7')['source'], 'gui');
  });
}
