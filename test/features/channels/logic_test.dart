import 'dart:convert';

import 'package:fc_channels/fc_channels.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/channels/channel_logic.dart';
import 'package:flutterclaw/features/channels/channel_refusal.dart';
import 'package:flutterclaw/features/channels/channel_words.dart';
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
      fieldProblem('signal', 'url', 'http://example.com'),
      FieldProblem.addressNotPrivate,
    );
    expect(fieldProblem('matrix', 'anything', 'at all'), isNull);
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
    expect(access.withoutGroup('-100'), {
      'groups': {'-100': null},
    });
    expect(access.withMention('-100', needed: false)['groups'], {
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
    expect(botChat(named('@x/../y')), isNull);
    expect(botChat(named(null)), isNull);
  });
}
