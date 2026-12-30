import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/src/api/prompt.dart';
import 'package:fc_runtime/src/migration/results_chat.dart';
import 'package:test/test.dart';

/// Results of routines can hold anything the user asked for, so a chat gets them
/// only when it is known whose it is.
void main() {
  /// Which of [chats] gets them. The messengers know who is in those of [known].
  /// Only a program seems to have written in those [byProgram].
  String? chosen(
    List<String> chats,
    JsonMap channels, {
    Map<String, String> known = const {},
    Set<String> byProgram = const {},
  }) {
    final chat = chatForResults(
      [
        for (final chat in chats)
          if (chat.split(' ') case [final channel, final id])
            DeliveryTarget(channel: channel, chatId: id),
      ],
      channels: {
        for (final MapEntry(:key, :value) in channels.entries)
          key: {'enabled': true, ...asJsonMap(value)!},
      },
      isWith: (chat, person) => known[chat.chatId] == person,
      isOnlyByProgram: (chat) => byProgram.contains(chat.chatId),
    );
    return chat == null ? null : '${chat.channel} ${chat.chatId}';
  }

  const ana = {
    'allow_from': ['1'],
  };
  const both = {
    'allow_from': ['1', '2'],
  };

  test('the only chat with somebody who may write', () {
    expect(chosen(['telegram 1'], {'telegram': ana}), 'telegram 1');
    expect(
      chosen(['telegram 2', 'telegram 1'], {'telegram': ana}),
      'telegram 1',
    );
    expect(chosen(['telegram 1'], {'telegram': both}), 'telegram 1');
    expect(chosen(['telegram 2'], {'telegram': ana}), isNull);
    expect(chosen(['telegram 1', 'telegram 2'], {'telegram': both}), isNull);
    expect(
      chosen(['telegram 1', 'signal 1'], {'telegram': ana, 'signal': ana}),
      isNull,
    );
  });

  test('whatever way an id is written', () {
    expect(
      chosen(
        ['signal +34611111111'],
        {
          'signal': {
            'allow_from': ['34 611 111 111'],
          },
        },
      ),
      'signal +34611111111',
    );
    // Not two that have no number at all.
    expect(
      chosen(
        ['signal self'],
        {
          'signal': {
            'allow_from': ['other'],
          },
        },
      ),
      isNull,
    );
  });

  test('of somebody who has another id than their chat of version 1', () {
    const chats = ['signal +34622222222', 'signal +34611111111'];
    const known = {'+34611111111': 'uuid-1', '+34622222222': 'uuid-2'};
    const letIn = {
      'allow_from': ['uuid-1'],
    };
    const said = {
      'allow_from': ['uuid-1', 'uuid-2'],
      'owners': ['uuid-1'],
    };
    for (final settings in [letIn, said]) {
      expect(chosen(chats, {'signal': settings}), isNull);
      expect(
        chosen(chats, {'signal': settings}, known: known),
        'signal +34611111111',
      );
    }
  });

  test('two chats with one person are not two people', () {
    const number = '34611111111@s.whatsapp.net';
    const other = '99@lid';
    const letIn = {
      'allow_from': [number],
    };
    for (final chats in const [
      ['whatsapp $other', 'whatsapp $number'],
      ['whatsapp $number', 'whatsapp $other'],
    ]) {
      expect(chosen(chats, {'whatsapp': letIn}), 'whatsapp $number');
      // The one used last.
      expect(
        chosen(chats, {'whatsapp': letIn}, known: {other: number}),
        chats.first,
      );
    }
  });

  test('strangers get none, and nobody does while they may be the user', () {
    const open = {'dm_policy': 'open'};
    expect(chosen(['telegram 1'], {'telegram': open}), isNull);
    expect(
      chosen(
        ['telegram 1', 'telegram 2'],
        {
          'telegram': {...open, ...ana},
        },
      ),
      isNull,
    );
    expect(
      chosen(
        ['telegram 1'],
        {
          'telegram': {...open, ...ana},
        },
      ),
      'telegram 1',
    );
    expect(
      chosen(
        ['telegram 1'],
        {
          'telegram': {...ana, 'dm_policy': 'off'},
        },
      ),
      isNull,
    );
  });

  test('a messenger that is off or gone counts for nothing', () {
    expect(
      chosen(
        ['telegram 1', 'signal 1'],
        {
          'telegram': {...ana, 'enabled': false},
          'signal': ana,
        },
      ),
      'signal 1',
    );
    expect(chosen(['telegram 1', 'signal 1'], {'signal': ana}), 'signal 1');
  });

  test('the word of the user decides, wherever they have given it', () {
    const said = {
      'allow_from': ['1', '2'],
      'owners': ['2'],
    };
    expect(
      chosen(['telegram 1', 'telegram 2'], {'telegram': said}),
      'telegram 2',
    );
    expect(
      chosen(['signal 1', 'telegram 2'], {'signal': ana, 'telegram': said}),
      'telegram 2',
    );
    // Theirs is not among the chats, or they have none there.
    expect(chosen(['telegram 1'], {'telegram': said}), isNull);
    expect(
      chosen(
        ['telegram 1'],
        {
          'telegram': {...ana, 'owners': <String>[]},
        },
      ),
      isNull,
    );
    // Their own number is their word as well.
    const own = {
      'account': '34600000000',
      'mode': 'self',
      'allow_from': ['34611111111@s.whatsapp.net'],
    };
    expect(
      chosen(
        [
          'whatsapp 34611111111@s.whatsapp.net',
          'whatsapp 34600000000@s.whatsapp.net',
        ],
        {'whatsapp': own},
      ),
      'whatsapp 34600000000@s.whatsapp.net',
    );
    expect(
      chosen(['whatsapp 34611111111@s.whatsapp.net'], {'whatsapp': own}),
      isNull,
    );
  });

  test('a new link of a number for the agent does not say who the user is', () {
    final (user, other, agents) = (
      '34611111111@s.whatsapp.net',
      '34622222222@s.whatsapp.net',
      '34600000000@s.whatsapp.net',
    );
    String? sentTo(String chat, List<String> letIn, {List<String>? owners}) =>
        chosen(
          ['whatsapp $chat'],
          {
            'whatsapp': {
              'account': '34600000000',
              'mode': 'number',
              // What the link says by itself.
              'owners': ['self', agents, ...?owners],
              'dm_policy': 'ask',
              'allow_from': letIn,
            },
          },
        );
    expect(sentTo(user, []), isNull);
    expect(sentTo(user, [user]), 'whatsapp $user');
    expect(sentTo(user, [other]), isNull);
    // They were let in after the update, and nobody has asked who is who.
    expect(sentTo(user, [user, other]), isNull);
    expect(sentTo(user, [user, other], owners: [user]), 'whatsapp $user');
    expect(sentTo(user, [user], owners: [other]), isNull);
    // The number is the agent's, and not where the user looks.
    expect(sentTo(agents, [user]), isNull);
  });

  test('a chat that a program made up is with nobody else', () {
    String? sentTo(JsonMap people, {required Set<String> byProgram}) => chosen(
      ['telegram 2', 'telegram 1'],
      {'telegram': people},
      byProgram: byProgram,
    );
    const everybody = {...ana, 'dm_policy': 'open'};
    expect(sentTo(everybody, byProgram: {}), isNull);
    expect(sentTo(everybody, byProgram: {'2'}), 'telegram 1');
    // It is no invention where somebody has let them in.
    expect(sentTo(ana, byProgram: {'1'}), 'telegram 1');
    expect(sentTo(both, byProgram: {'1'}), isNull);
    expect(sentTo(both, byProgram: {'2'}), isNull);
  });

  test('on Discord and Slack once it is known who is in it', () {
    expect(chosen(['discord 9', 'discord 8'], {'discord': ana}), isNull);
    expect(
      chosen(['discord 9', 'discord 8'], {'discord': ana}, known: {'8': '1'}),
      'discord 8',
    );
    // The other one could be with somebody else who may write.
    expect(
      chosen(['discord 9', 'discord 8'], {'discord': both}, known: {'8': '1'}),
      isNull,
    );
    expect(
      chosen(
        ['discord 9', 'discord 8'],
        {
          'discord': {
            ...both,
            'owners': ['1'],
          },
        },
        known: {'8': '1'},
      ),
      'discord 8',
    );
    // They may all be groups, so they do not stand in the way.
    expect(
      chosen(['discord 9', 'telegram 1'], {'discord': ana, 'telegram': ana}),
      'telegram 1',
    );
    // Slack says which of its chats are private.
    expect(chosen(['slack D1'], {'slack': ana}), 'slack D1');
    expect(chosen(['slack D1', 'slack D2'], {'slack': ana}), isNull);
    expect(chosen(['slack D1'], {'slack': both}), isNull);
    // Whoever it is, there was no other chat.
    for (final chat in ['slack D1', 'discord D1']) {
      final channels = {chat.split(' ').first: both};
      expect(chosen([chat], channels, known: {'D1': '2'}), chat);
      expect(chosen([chat], channels, known: {'D1': '3'}), isNull);
    }
  });
}
