import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support.dart';

/// Where everybody could write to version 1, nobody had to say which of them is
/// the user. After the update that decides who has a contact's rights.
void main() {
  late UpdatedPhone phone;
  late LocalRuntime runtime;
  setUp(() => phone = UpdatedPhone());

  const usual = <String, JsonMap>{
    'telegram': {'token': 'token-of-a-test'},
    'discord': {'token': 'token-of-a-test'},
    'slack': {'bot_token': 'bot-of-a-test', 'app_token': 'app-of-a-test'},
    'signal': {'api_url': 'http://192.168.1.5:8080', 'account': '+34600000000'},
    'whatsapp': {'self_chat_mode': false},
  };

  /// Updates a phone with the messenger [id], on which people wrote in [chats],
  /// one after the other. None of them is on the list of chats any more. Those in
  /// [byProgram] were begun by a program, which gave them that name.
  Future<void> update(
    String id,
    JsonMap settings,
    List<String> chats, {
    Set<String> byProgram = const {},
  }) async {
    phone.legacy.config({
      'channels': {
        id: {'enabled': true, ...usual[id]!, ...settings},
      },
    });
    for (final (index, chat) in chats.indexed) {
      phone.legacy
          .transcript(
            '$id:$chat',
            at: DateTime.utc(2026, 5, 1 + index),
            channelType: byProgram.contains(chat) ? 'webhook' : null,
          )
          .user('Hi');
    }
    runtime = await phone.update();
  }

  Object? of(String id, String setting) =>
      runtime.config.value('channels.$id.$setting');

  /// What the messenger itself has to find out, or ask the user.
  Object? leftOf(String id) =>
      jsonDecode(runtime.storage.read('channels.$id.old_people') ?? 'null');

  Object? namesOf(String id) =>
      jsonDecode(runtime.storage.read('channels.$id.names') ?? 'null');

  const open = {'dm_policy': 'open', 'allow_from': <String>[]};

  group('the only one who wrote is let in', () {
    test('where everybody was meant to write', () async {
      await update('telegram', open, ['-500', '100']);
      expect(of('telegram', 'allow_from'), ['100']);
      expect(of('telegram', 'dm_policy'), 'open');
      // Whether that is the user is asked, as of everybody who may write.
      expect(of('telegram', 'owners'), isNull);
      expect(leftOf('telegram'), isNull);
    });

    test('where the list was empty', () async {
      await update('telegram', {'dm_policy': 'allowlist'}, ['100']);
      expect(of('telegram', 'allow_from'), ['100']);
      expect(of('telegram', 'dm_policy'), 'ask');
    });

    test('on Signal, which had only a list', () async {
      await update('signal', const {}, ['+15551234567']);
      expect(of('signal', 'allow_from'), ['+15551234567']);
      expect(of('signal', 'dm_policy'), 'ask');
    });

    test('on WhatsApp with a number for the agent', () async {
      phone.legacy.whatsAppLink(
        '34600000000',
        lidToPn: {'888@lid': '34611111111@s.whatsapp.net'},
      );
      // The second is what the number wrote to itself.
      await update('whatsapp', open, ['888@lid', '34600000000@s.whatsapp.net']);
      expect(of('whatsapp', 'allow_from'), ['34611111111@s.whatsapp.net']);
      expect(leftOf('whatsapp'), isNull);
    });
  });

  group('a conversation that a program had named', () {
    test('as no chat can be called is with nobody', () async {
      const name = 'orders';
      for (final (id, settings, chat) in [
        ('telegram', open, '100'),
        ('signal', const <String, Object?>{}, '+15551234567'),
        ('whatsapp', open, '34611111111@s.whatsapp.net'),
        ('discord', open, '9001'),
        ('slack', const <String, Object?>{}, 'D1'),
      ]) {
        for (final others in [
          [chat],
          <String>[],
        ]) {
          phone = UpdatedPhone();
          phone.legacy.whatsAppLink('34600000000');
          await update(id, settings, [...others, name], byProgram: {name});
          final isAnybody = others.isNotEmpty;
          final isKnown = id != 'discord' && id != 'slack';
          expect(
            of(id, 'allow_from'),
            isAnybody && isKnown ? others : isNull,
            reason: '$id $others',
          );
          expect(
            leftOf(id),
            isAnybody && !isKnown
                ? {'people': <Object?>[], 'chats': others}
                : isNull,
            reason: '$id $others',
          );
        }
      }
    });

    test('by a number is perhaps with the user', () async {
      const chats = ['+15551234567', '+15557654321'];
      await update('signal', const {}, chats, byProgram: {chats.first});
      expect(of('signal', 'allow_from'), isNull);
      expect(leftOf('signal'), {
        'people': chats.reversed.toList(),
        'chats': <Object?>[],
      });
    });
  });

  test('of several the user says who they are, with names', () async {
    phone.legacy
      ..writeJson('credentials/telegram-pairing.json', [
        for (final (id, name) in [('200', 'Ben\n'), ('300', 'Cleo')])
          {
            'channel': 'telegram',
            'senderId': id,
            'senderName': name,
            'code': 'ABCDEFGH',
            'createdAt': '2026-05-01T10:00:00',
          },
      ])
      ..writeJson('credentials/signal-allowFrom.json', <Object?>[]);
    await update('telegram', open, ['200', '-500', '100']);
    expect(of('telegram', 'allow_from'), isNull);
    // Whoever wrote last comes first. The third never got in.
    expect(leftOf('telegram'), {
      'people': ['100', '200'],
      'chats': <Object?>[],
    });
    expect(namesOf('telegram'), {'200': 'Ben'});
  });

  test('whoever was let in one by one before that still is', () async {
    phone.legacy.writeJson('credentials/telegram-allowFrom.json', [
      {'id': '100', 'name': 'Ana'},
    ]);
    await update('telegram', open, ['100', '200']);
    expect(of('telegram', 'allow_from'), ['100']);
    expect(leftOf('telegram'), {
      'people': ['200'],
      'chats': <Object?>[],
    });
    expect(namesOf('telegram'), {'100': 'Ana'});
  });

  test('Discord and Slack say it with the next message of a chat', () async {
    await update('discord', open, ['9001', '42']);
    expect(of('discord', 'allow_from'), isNull);
    expect(leftOf('discord'), {
      'people': <Object?>[],
      'chats': ['42', '9001'],
    });

    phone = UpdatedPhone();
    await update('slack', const {}, ['D1', 'C1']);
    expect(of('slack', 'allow_from'), isNull);
    expect(leftOf('slack'), {
      'people': <Object?>[],
      'chats': ['D1'],
    });
  });

  test('nobody comes in where version 1 had a list of people', () async {
    const others = [
      {'dm_policy': 'pairing'},
      {
        'dm_policy': 'allowlist',
        'allow_from': ['300'],
      },
      // This was nobody, whatever it was meant to be.
      {
        'dm_policy': 'allowlist',
        'allow_from': ['*'],
      },
      {'dm_policy': 'disabled'},
    ];
    for (final settings in others) {
      for (final id in ['telegram', 'discord']) {
        phone = UpdatedPhone();
        await update(id, settings, ['100']);
        expect(
          of(id, 'allow_from'),
          anyOf(isNull, ['300']),
          reason: '$settings',
        );
        expect(leftOf(id), isNull, reason: '$settings');
      }
    }
  });
}
