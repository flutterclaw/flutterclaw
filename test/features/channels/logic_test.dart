import 'dart:convert';

import 'package:fc_channels/fc_channels.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/parts/who_is_you.dart';
import 'package:flutterclaw/features/channels/channel_logic.dart';
import 'package:flutterclaw/features/channels/channel_refusal.dart';
import 'package:flutterclaw/features/channels/member_ids.dart';
import 'package:flutterclaw/local/this_phone.dart'
    show ChannelFault, ChannelView;

import 'channels_world.dart' show words;

// Built here, so that no file holds something that looks like a real secret.
final _telegram = '${'1' * 9}:${'A' * 35}';
final _bot = 'xoxb-${'1' * 12}';

void main() {
  test('a token is found inside of what was copied with it', () {
    expect(
      cleanValue('telegram', 'token', 'Use this token: $_telegram\nKeep it'),
      _telegram,
    );
    expect(cleanValue('slack', 'bot_token', ' $_bot '), _bot);
    expect(
      cleanValue('signal', 'number', '+34 600-00 (00) 00'),
      '+34600000000',
    );
    expect(
      cleanValue('signal', 'number', '\u2068+1.202\u2011555/0100\u2069'),
      '+12025550100',
    );
    expect(
      cleanValue('signal', 'url', '192.168.1.10:8080'),
      'http://192.168.1.10:8080',
    );
  });

  test('a mistake is named only once it is one', () {
    expect(fieldProblem('telegram', 'token', '1234'), isNull);
    expect(fieldProblem('telegram', 'token', '1234:AA'), isNull);
    expect(
      fieldProblem('telegram', 'token', 'hello'),
      FieldProblem.telegramToken,
    );
    expect(fieldProblem('slack', 'bot_token', 'xo'), isNull);
    expect(
      fieldProblem('slack', 'bot_token', 'xapp-1'),
      FieldProblem.slackBotToken,
    );
    expect(
      fieldProblem('slack', 'app_token', _bot),
      FieldProblem.slackAppToken,
    );
    expect(fieldProblem('signal', 'number', '600'), FieldProblem.phoneNumber);
    expect(
      fieldProblem('signal', 'url', 'http://ana:secret@example.com'),
      FieldProblem.address,
    );
    expect(fieldProblem('matrix', 'anything', 'at all'), isNull);
  });

  test('a server without encryption works, and is told apart', () {
    const rented = 'http://8.8.8.8:8080';
    final server = const SignalChannel().fields.first;
    expect(server.key, 'url');
    expect(fieldProblem('signal', 'url', rented), isNull);
    expect(isFilled('signal', server, rented), isTrue);
    expect(isExposed('signal', 'url', rented), isTrue);
    expect(isExposed('signal', 'url', 'https://8.8.8.8:8080'), isFalse);
    expect(isExposed('signal', 'url', '192.168.1.10:8080'), isFalse);
    expect(isExposed('signal', 'url', ''), isFalse);
    expect(isExposed('signal', 'number', rented), isFalse);
  });

  test('only what may work is sent', () {
    final token = const TelegramChannel().fields.first;
    expect(isFilled('telegram', token, '123:abc'), isFalse);
    expect(isFilled('telegram', token, _telegram), isTrue);
    final signal = const SignalChannel().fields;
    final login = signal.firstWhere((field) => field.key == 'login');
    expect(isFilled('signal', login, ''), isTrue);
    expect(isFilled('signal', signal.first, ''), isFalse);
  });

  test('a switch is on also when a file says it as a word', () {
    expect(isOn('yes'), isTrue);
    expect(isOn(true), isTrue);
    expect(isOn(null), isFalse);
    expect(isOn('no'), isFalse);
  });

  test('the invite link of a Discord bot comes from its token', () {
    final id = base64Url.encode(utf8.encode('123456789012345678'));
    final link = discordInvite('$id.xx.yy')!;
    expect(link.host, 'discord.com');
    expect(link.queryParameters['client_id'], '123456789012345678');
    expect(link.queryParameters['permissions'], '274878008320');
    expect(discordInvite('nonsense'), isNull);
    expect(discordInvite('a.b.c'), isNull);
    expect(discordInvite('${base64Url.encode([255, 254])}.b.c'), isNull);
  });

  test('who may write is read and changed', () {
    final access = Access({
      'owners': ['1'],
      'allow_from': ['1', '2'],
      'groups': {
        '-100': {'require_mention': true},
      },
    });
    expect(access.policy, 'ask');
    expect(access.owners, ['1']);
    expect(access.people, ['2']);
    expect(access.withOwner('2'), {
      'owners': ['1', '2'],
    });
    expect(access.without('1'), {
      'owners': <String>[],
      'allow_from': ['2'],
    });
    expect(access.without('2'), {
      'allow_from': ['1'],
    }, reason: 'it says nothing about who the user is');
    expect(access.withoutGroup('-100'), {
      'groups': {'-100': null},
    });
    expect(access.withRule('-100', 'require_mention', false)['groups'], {
      '-100': {'require_mention': false},
    });
    expect(Access({'dm_policy': 'something new'}).policy, 'off');
    expect(Access({'owners': 'broken', 'groups': 3}).owners, isEmpty);
  });

  test('two groups removed at once are both named', () {
    const rules = {'require_mention': true};
    const before = {
      'groups': {'a': rules, 'b': rules, 'c': rules},
    };
    var after = {...before, ...Access(before).withoutGroup('a')};
    after = {...after, ...Access(after).withoutGroup('b')};
    expect(settingsPatch(before, after), {
      'groups': {'a': null, 'b': null, 'c': rules},
    });
  });

  group('every fault', () {
    ChannelView of(String id, ChannelFault fault, List<String> details) =>
        ChannelView(
          id: id,
          name: id.toUpperCase(),
          isConfigured: true,
          isEnabled: true,
          state: 'needs_attention',
          detail: 'A sentence for the log.',
          fault: fault,
          faultDetails: details,
        );

    test('has its own words, and they are not those of the log', () {
      for (final id in [...guidedChannels, 'matrix']) {
        final texts = <String, ChannelFault>{};
        for (final fault in ChannelFault.values) {
          final text = words.channelAttention(of(id, fault, const []));
          expect(texts[text], isNull, reason: '$id ${fault.name}: $text');
          texts[text] = fault;
          final quotes = const {ChannelFault.other, ChannelFault.refused};
          expect(
            text.contains('A sentence for the log.'),
            quotes.contains(fault),
            reason: '$id ${fault.name}',
          );
        }
      }
    });

    test('has something to do that is there', () {
      for (final fault in ChannelFault.values) {
        final remedy = remedyFor(fault);
        for (final id in ['discord', 'slack']) {
          expect(
            faultPage(id, fault, const []) != null,
            remedy == ChannelRemedy.openPage,
            reason: fault.name,
          );
        }
      }
      expect(remedyFor(ChannelFault.agentMissing), ChannelRemedy.chooseAgent);
    });

    test('names the field, the rights and the page it is about', () {
      expect(
        words.channelAttention(
          of('signal', ChannelFault.incomplete, ['number']),
        ),
        words.channelsFaultIncomplete(words.channelsNumber),
      );
      expect(
        words.channelAttention(
          of('slack', ChannelFault.malformed, ['app_token']),
        ),
        words.channelsNotAppToken,
      );
      expect(
        words.channelAttention(
          of('slack', ChannelFault.scopesMissing, ['chat:write', 'users:read']),
        ),
        contains('chat:write, users:read'),
      );
      const page = 'https://discord.com/developers/applications/1/bot';
      const intent = ChannelFault.messageContentIntent;
      expect('${faultPage('discord', intent, [page])}', page);
      expect(faultPage('discord', intent, ['javascript:1'])?.scheme, 'https');
    });
  });

  test('a name never stands alone', () {
    expect(words.channelPerson('Ben', '42'), 'Ben (42)');
    expect(words.channelPerson(null, '42'), '42');
    expect(words.channelPerson(' ', '42'), '42');
    expect(words.channelPerson('42', '42'), '42');
  });

  test('the chat with a Telegram bot is made of its name only', () {
    ChannelView named(String? name) => ChannelView(
      id: 'telegram',
      name: 'Telegram',
      isConfigured: true,
      isEnabled: true,
      state: 'connected',
      accountName: name,
    );
    expect('${botChat(named('@molty_bot'))}', 'https://t.me/molty_bot');
    expect(
      '${botChat(named('@molty_bot'), code: 'Ab-_9')}',
      'https://t.me/molty_bot?start=Ab-_9',
    );
    expect(botChat(named('@x/../y')), isNull);
    expect(botChat(named(null)), isNull);
  });

  test('ids typed by hand are those the messengers use', () {
    const discord = '123456789012345678';
    const uuid = '0a1b2c3d-1111-4222-8333-444455556666';
    for (final (messenger, member, text, id) in [
      ('telegram', Member.person, ' 5521007 ', '5521007'),
      ('telegram', Member.person, '@ana', null),
      ('telegram', Member.person, '-1002233445', null),
      ('telegram', Member.group, '-1002233445', '-1002233445'),
      ('telegram', Member.group, '\u22121002233445', '-1002233445'),
      ('telegram', Member.group, '1002233445', null),
      (
        'telegram',
        Member.group,
        'https://t.me/c/2233445566/7/8',
        '-1002233445566',
      ),
      ('telegram', Member.group, 't.me/c/2233445566/7', '-1002233445566'),
      ('telegram', Member.group, 'https://t.me/climbing/7', null),
      ('discord', Member.person, '<@$discord>', discord),
      ('discord', Member.person, 'ana', null),
      (
        'discord',
        Member.group,
        'https://discord.com/channels/1/$discord',
        discord,
      ),
      ('discord', Member.group, discord, discord),
      ('slack', Member.person, 'U012AB3CD', 'U012AB3CD'),
      (
        'slack',
        Member.person,
        'https://x.slack.com/team/U012AB3CD',
        'U012AB3CD',
      ),
      ('slack', Member.person, 'C012AB3CD', null),
      (
        'slack',
        Member.group,
        'https://x.slack.com/archives/C012AB3CD/p1',
        'C012AB3CD',
      ),
      ('slack', Member.group, '#general', null),
      ('signal', Member.person, '+1 (202) 555-0100', '+12025550100'),
      ('signal', Member.person, '2025550100', null),
      // As an iPhone copies it out of the contacts.
      (
        'signal',
        Member.person,
        '\u202a+34\u00a0600\u2011000\u2011000\u202c',
        '+34600000000',
      ),
      ('telegram', Member.person, '\u200e123456789\u200e', '123456789'),
      (
        'slack',
        Member.group,
        'https://app.slack.com/client/T0123ABCD/C0123ABCD',
        'C0123ABCD',
      ),
      ('signal', Member.person, uuid.toUpperCase(), uuid),
      ('signal', Member.group, 'group.YWJjZGVm=', 'group.YWJjZGVm='),
      ('signal', Member.group, 'Family', null),
      ('matrix', Member.person, 'a b', null),
    ]) {
      expect(memberId(messenger, member, text), id, reason: '$messenger $text');
    }
  });
}
