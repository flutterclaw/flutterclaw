import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support.dart';

const _own = '34600000000';
const _ana = '34611111111';

void main() {
  late UpdatedPhone phone;
  setUp(() => phone = UpdatedPhone());

  void settings(Map<String, Object?> whatsApp) => phone.legacy.config({
    'channels': {'whatsapp': whatsApp},
  });

  Future<(JsonMap?, List<MigrationNotice>, int)> update() async {
    final report = (await phone.migrate())!;
    final runtime = await phone.open();
    return (
      asJsonMap(runtime.config.value('channels'))?.object('whatsapp'),
      report.notices,
      report.counts.channels,
    );
  }

  List<MigrationNoticeKind> about(List<MigrationNotice> notices) => [
    for (final notice in notices)
      if (notice.values['channel'] == 'whatsapp') notice.kind,
  ];

  test('chats go on under the number of the person', () async {
    phone.legacy
      ..whatsAppLink(
        _own,
        lid: '777',
        lidToPn: {'888@lid': '$_ana@s.whatsapp.net'},
      )
      ..transcript(
        'whatsapp:$_ana@s.whatsapp.net',
        at: DateTime.utc(2026, 2),
      ).user('Before WhatsApp had another id for her')
      ..transcript('whatsapp:888@lid', at: DateTime.utc(2026, 3)).user('Hello')
      ..transcript('whatsapp:777@lid', at: DateTime.utc(2026, 4)).user('Mine')
      ..transcript('whatsapp:999@lid', at: DateTime.utc(2026, 5)).user('Who?');
    settings({'enabled': true});
    final runtime = await phone.update();
    SessionRecord? chatWith(String id) =>
        runtime.sessions.findByKey('agent:default:whatsapp:direct:$id');
    final ana = chatWith('$_ana@s.whatsapp.net')!;
    expect((ana.preview, ana.chatId), ('Hello', '$_ana@s.whatsapp.net'));
    final before = runtime.sessions.search('"another id"').single.session;
    expect(runtime.sessions.resolve(before.id), ana.id);
    expect(chatWith('$_own@s.whatsapp.net')!.preview, 'Mine');
    expect(chatWith('999@lid')!.preview, 'Who?', reason: 'nobody knows it');
  });

  test('of two that version 1 had for one person, the last used', () async {
    final legacy = phone.legacy
      ..whatsAppLink(
        _own,
        lid: '777',
        lidToPn: {'888@lid': '$_ana@s.whatsapp.net'},
      );
    final inUse = legacy.transcript('whatsapp:888@lid', at: DateTime.utc(2026))
      ..user('What we talk about');
    const number = 'whatsapp:$_ana@s.whatsapp.net';
    final once = legacy.transcript(number, at: DateTime.utc(2026, 3))
      ..user('Only once');
    legacy.index([
      inUse.entry('whatsapp:888@lid', lastActivity: DateTime.utc(2026, 4)),
      once.entry(number),
    ]);
    settings({'enabled': true});
    final runtime = await phone.update();
    final chat = runtime.sessions.findByKey(
      'agent:default:whatsapp:direct:$_ana@s.whatsapp.net',
    );
    expect(chat!.preview, 'What we talk about');
    final other = runtime.sessions.search('"Only once"').single.session;
    expect(runtime.sessions.resolve(other.id), chat.id);
  });

  test('nobody is taken for the user', () async {
    phone.legacy
      ..whatsAppLink(
        _own,
        lid: '777',
        // Version 1 wrote these down when the user wrote from another device.
        lidToPn: {
          '777@lid': '$_ana@s.whatsapp.net',
          '888@lid': '$_own@s.whatsapp.net',
        },
      )
      ..transcript('whatsapp:777@lid', at: DateTime.utc(2026, 4)).user('Mine')
      ..transcript('whatsapp:888@lid', at: DateTime.utc(2026, 5)).user('Hello');
    settings({'enabled': true});
    final runtime = await phone.update();
    SessionRecord? chatWith(String id) =>
        runtime.sessions.findByKey('agent:default:whatsapp:direct:$id');
    expect(chatWith('$_own@s.whatsapp.net')!.preview, 'Mine');
    expect(chatWith('888@lid')!.preview, 'Hello');
    expect(chatWith('$_ana@s.whatsapp.net'), isNull);
  });

  test('a pair that was overwritten is found the other way round', () async {
    phone.legacy
      ..whatsAppLink(
        _own,
        lid: '777',
        lidToPn: {'888@lid': '$_own@s.whatsapp.net'},
        pnToLid: {
          '$_ana@s.whatsapp.net': '888@lid',
          '$_own@s.whatsapp.net': '888@lid',
        },
      )
      ..transcript('whatsapp:777@lid', at: DateTime.utc(2026, 4)).user('Mine')
      ..transcript('whatsapp:888@lid', at: DateTime.utc(2026, 5)).user('Hello');
    settings({'enabled': true});
    final runtime = await phone.update();
    SessionRecord? chatWith(String id) =>
        runtime.sessions.findByKey('agent:default:whatsapp:direct:$id');
    expect(chatWith('$_own@s.whatsapp.net')!.preview, 'Mine');
    expect(chatWith('$_ana@s.whatsapp.net')!.preview, 'Hello');
  });

  test('a number for the agent keeps who was let in, in any writing', () async {
    phone.legacy
      ..whatsAppLink(_own, lidToPn: {'888@lid': '34622222222@s.whatsapp.net'})
      ..writeJson('credentials/whatsapp-allowFrom.json', [
        {'id': '34633333333@s.whatsapp.net', 'name': 'Eva'},
      ]);
    settings({
      'enabled': true,
      'self_chat_mode': false,
      'dm_policy': 'pairing',
      'allow_from': ['+34 611 111 111', '888:4@lid', '999@lid'],
    });
    final (channel, notices, count) = await update();
    expect(channel, {
      'enabled': true,
      'account': _own,
      'mode': 'number',
      'dm_policy': 'ask',
      // Nobody is taken for the owner: the app asks which of them it is.
      'allow_from': [
        '$_ana@s.whatsapp.net',
        '34622222222@s.whatsapp.net',
        '34633333333@s.whatsapp.net',
        '999@lid',
      ],
    });
    expect(about(notices), isEmpty);
    expect(count, 1);
  });

  for (final (isOwn, policy, listed, expected, notice)
      in <(bool, String?, List<String>, String, MigrationNoticeKind?)>[
        // What the user had chosen stays.
        (false, 'open', [], 'open', MigrationNoticeKind.channelStaysOpen),
        (true, 'open', [], 'open', MigrationNoticeKind.channelStaysOpen),
        (false, 'allowlist', [_ana], 'allowlist', null),
        (true, 'allowlist', [_ana], 'allowlist', null),
        (false, 'pairing', [], 'ask', null),
        (true, 'disabled', [_ana], 'off', null),
        // An empty list let everybody in, which nobody had chosen.
        (false, 'allowlist', [], 'ask', MigrationNoticeKind.channelNowAsks),
        (
          true,
          'allowlist',
          [],
          'allowlist',
          MigrationNoticeKind.channelNowListed,
        ),
        // Everybody who knows the user got a code.
        (
          true,
          'pairing',
          [],
          'allowlist',
          MigrationNoticeKind.channelNowListed,
        ),
        (true, null, [], 'allowlist', MigrationNoticeKind.channelNowListed),
      ]) {
    final number = isOwn ? 'the own number' : 'a number of the agent';
    test('$policy with $listed and $number is $expected', () async {
      phone.legacy.whatsAppLink(_own);
      settings({
        'enabled': true,
        if (!isOwn) 'self_chat_mode': false,
        'dm_policy': ?policy,
        'allow_from': listed,
      });
      final (channel, notices, _) = await update();
      expect(channel!['dm_policy'], expected);
      expect(channel['mode'], isOwn ? 'self' : 'number');
      expect(about(notices), [?notice]);
    });
  }

  test('people who were let in stay so with the own number', () async {
    phone.legacy.whatsAppLink(_own);
    settings({
      'enabled': true,
      'dm_policy': 'allowlist',
      'allow_from': [_ana],
    });
    final (channel, notices, _) = await update();
    expect(channel, {
      'enabled': true,
      'account': _own,
      'mode': 'self',
      'dm_policy': 'allowlist',
      'owners': ['self', '$_own@s.whatsapp.net'],
      'allow_from': ['$_ana@s.whatsapp.net'],
    });
    expect(about(notices), isEmpty);
  });

  test('a link that was turned off stays off', () async {
    phone.legacy.whatsAppLink(_own);
    settings({'enabled': false, 'dm_policy': 'disabled'});
    final (channel, notices, count) = await update();
    expect(channel!['enabled'], isFalse);
    expect(channel['dm_policy'], 'off');
    expect(about(notices), isEmpty);
    expect(count, 0);
  });

  test('without a link it has to be linked again', () async {
    settings({'enabled': true});
    // Version 1 made this file as soon as somebody looked at the page.
    File('${phone.legacy.whatsApp}/creds.json')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{"me": null, "account": null}');
    final (channel, notices, _) = await update();
    expect(channel, isNull);
    expect(about(notices), [MigrationNoticeKind.channelUnsupported]);
  });

  group('the settings for a phone that had moved in before', () {
    Future<Map<String, Object?>?> read() => version1WhatsAppSettings(
      whatsAppDirectory: phone.legacy.whatsApp,
      oldDirectory: phone.legacy.path,
    );

    test('are those of the update', () async {
      expect(await read(), isNull);
      phone.legacy.whatsAppLink(_own);
      settings({'enabled': true, 'self_chat_mode': false});
      expect(await read(), {
        'enabled': true,
        'account': _own,
        'mode': 'number',
        'dm_policy': 'ask',
      });
      // The old data was deleted in the meantime.
      phone.legacy.directory.deleteSync(recursive: true);
      expect(await read(), {
        'enabled': true,
        'account': _own,
        'mode': 'self',
        'dm_policy': 'allowlist',
        'owners': ['self', '$_own@s.whatsapp.net'],
      });
    });

    test('let in the only one who wrote where everybody could', () async {
      phone.legacy.whatsAppLink(
        _own,
        lidToPn: {'888@lid': '$_ana@s.whatsapp.net'},
      );
      settings({'enabled': true, 'self_chat_mode': false, 'dm_policy': 'open'});
      for (final chat in [
        'whatsapp:888@lid',
        'whatsapp:$_ana@s.whatsapp.net',
        'whatsapp:120363@g.us',
        'telegram:100',
      ]) {
        phone.legacy.transcript(chat).user('Hi');
      }
      phone.legacy
          .transcript('whatsapp:orders', channelType: 'webhook')
          .user('Two loaves');
      expect((await read())!['allow_from'], ['$_ana@s.whatsapp.net']);
      phone.legacy.transcript('whatsapp:999@lid').user('Hi');
      expect((await read())!['allow_from'], isNull);
    });
  });
}
