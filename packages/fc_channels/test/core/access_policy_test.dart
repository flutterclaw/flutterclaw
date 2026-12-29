import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_channels/src/adapter/channel_event.dart';
import 'package:fc_channels/src/core/access_policy.dart';
import 'package:fc_channels/src/core/called_by_name.dart';
import 'package:fc_channels/src/core/channel_rules.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

final DateTime _now = DateTime.utc(2027, 1, 4, 12);

MessageReceived _message({
  String from = 'ana',
  String? group,
  bool isForUs = true,
  bool isBot = false,
  Set<String> aliases = const {},
  Duration age = Duration.zero,
  String text = 'hi',
}) => MessageReceived(
  id: '1',
  chat: ChatRef(
    id: group ?? from,
    kind: group == null ? ChatKind.direct : ChatKind.group,
  ),
  sender: SenderRef(id: from, aliases: aliases, isBot: isBot),
  at: _now.subtract(age),
  text: text,
  isForUs: isForUs,
);

Access _decide(ChannelEvent event, JsonMap settings) => decideAccess(
  event,
  ChannelRules.of({'enabled': true, ...settings}),
  ownId: 'bot',
  now: _now,
);

void main() {
  group('direct messages', () {
    for (final (name, settings, expected) in <(String, JsonMap, Access)>[
      ('nothing set', {}, Access.askOwner),
      ('ask', {'dm_policy': 'ask'}, Access.askOwner),
      (
        'ask, and listed',
        {
          'dm_policy': 'ask',
          'allow_from': ['ana'],
        },
        Access.run,
      ),
      (
        'allowlist, and listed',
        {
          'dm_policy': 'allowlist',
          'allow_from': ['ana'],
        },
        Access.run,
      ),
      (
        'an empty allowlist lets nobody in',
        {'dm_policy': 'allowlist', 'allow_from': <Object?>[]},
        Access.drop,
      ),
      ('allowlist without a list', {'dm_policy': 'allowlist'}, Access.drop),
      (
        'allowlist of the wrong type',
        {'dm_policy': 'allowlist', 'allow_from': 'ana'},
        Access.drop,
      ),
      (
        'a wildcard means nothing',
        {
          'dm_policy': 'allowlist',
          'allow_from': ['*'],
        },
        Access.drop,
      ),
      (
        'off, even if listed',
        {
          'dm_policy': 'off',
          'allow_from': ['ana'],
        },
        Access.drop,
      ),
      (
        'an unknown policy, such as one of version 1',
        {
          'dm_policy': 'pairing',
          'allow_from': ['ana'],
        },
        Access.drop,
      ),
      ('open lets everybody in', {'dm_policy': 'open'}, Access.run),
      (
        'open while the channel is off',
        {'enabled': false, 'dm_policy': 'open'},
        Access.drop,
      ),
      (
        'a policy of the wrong type',
        {
          'dm_policy': true,
          'allow_from': ['ana'],
        },
        Access.drop,
      ),
      (
        'an owner need not be listed',
        {
          'dm_policy': 'allowlist',
          'owners': ['ana'],
        },
        Access.run,
      ),
      (
        'the channel is off',
        {
          'enabled': false,
          'allow_from': ['ana'],
        },
        Access.drop,
      ),
      (
        'the switch has the wrong type',
        {
          'enabled': 'yes',
          'allow_from': ['ana'],
        },
        Access.drop,
      ),
    ]) {
      test(name, () => expect(_decide(_message(), settings), expected));
    }

    test('an id typed as a number counts', () {
      final settings = {
        'dm_policy': 'allowlist',
        'allow_from': [42],
      };
      expect(_decide(_message(from: '42'), settings), Access.run);
    });

    test('another id of the same person counts, a name does not', () {
      final settings = {
        'dm_policy': 'allowlist',
        'allow_from': ['lid:7'],
      };
      expect(_decide(_message(aliases: {'lid:7'}), settings), Access.run);
      expect(_decide(_message(aliases: {'lid:8'}), settings), Access.drop);
    });
  });

  group('with an account that the owner uses themselves', () {
    Access decide(MessageReceived event, JsonMap settings) => decideAccess(
      event,
      ChannelRules.of({'enabled': true, ...settings}, ownersId: 'self'),
      ownId: 'bot',
      now: _now,
    );

    test('the owner is answered whatever the policy says', () {
      for (final policy in ['ask', 'allowlist', 'open', 'off', 'nonsense']) {
        expect(
          decide(_message(from: 'self'), {'dm_policy': policy}),
          Access.run,
        );
      }
      expect(decide(_message(from: 'self'), {'enabled': false}), Access.drop);
    });

    test('nobody else is an owner, whatever the settings say', () {
      final settings = {
        'dm_policy': 'allowlist',
        'owners': ['self', 'ana'],
      };
      expect(decide(_message(), settings), Access.drop);
      final rules = ChannelRules.of(settings, ownersId: 'self');
      expect(rules.isOwner(const SenderRef(id: 'ana')), isFalse);
      expect(rules.isOwner(const SenderRef(id: 'self')), isTrue);
    });

    test('nobody hears a word while no policy is set', () {
      expect(decide(_message(), const {}), Access.drop);
    });

    test('a group that was not added is no question', () {
      expect(decide(_message(group: 'g'), {'dm_policy': 'open'}), Access.drop);
      expect(decide(_message(group: 'g', from: 'self'), const {}), Access.drop);
      expect(
        decide(_message(group: 'g'), {
          'groups': {
            'g': {'enabled': true},
          },
        }),
        Access.run,
      );
    });
  });

  test('says who may be written to', () {
    const direct = ChatRef(id: 'ana', kind: ChatKind.direct);
    const group = ChatRef(id: 'g', kind: ChatKind.group);
    Standing standing(ChatRef chat, JsonMap settings) =>
        standingOf(chat, null, ChannelRules.of({'enabled': true, ...settings}));
    expect(standing(direct, {}), Standing.asked);
    expect(standing(direct, {'dm_policy': 'allowlist'}), Standing.ignored);
    expect(standing(direct, {'dm_policy': 'open'}), Standing.letIn);
    expect(
      standing(direct, {
        'allow_from': ['ana'],
      }),
      Standing.letIn,
    );
    expect(
      standing(direct, {'enabled': false, 'dm_policy': 'open'}),
      Standing.ignored,
    );
    expect(standing(group, {}), Standing.asked);
    expect(
      standing(group, {
        'groups': {
          'g': {'enabled': true},
        },
      }),
      Standing.letIn,
    );
  });

  group('groups', () {
    JsonMap group(JsonMap rules) => {
      'owners': ['me'],
      'groups': {'g': rules},
    };

    test('the name of the agent addresses it where it was added', () {
      Access decide(String text, JsonMap settings, {String from = 'ana'}) =>
          decideAccess(
            _message(group: 'g', from: from, isForUs: false, text: text),
            ChannelRules.of({'enabled': true, ...settings}),
            ownId: 'bot',
            now: _now,
            agentName: 'Molty',
          );
      final added = group({'enabled': true});
      expect(decide('Molty, when is dinner?', added), Access.run);
      expect(decide('When is dinner?', added), Access.contextOnly);
      expect(decide('Molty, when is dinner?', const {}), Access.drop);
      expect(decide('Molty?', group({'enabled': false})), Access.drop);
      final closed = group({
        'enabled': true,
        'allow_from': ['ben'],
      });
      expect(decide('Molty?', closed), Access.drop);
      expect(decide('Molty?', closed, from: 'me'), Access.run);
    });

    test('a name counts as a word of its own, in any script', () {
      for (final (text, name) in [
        ('molty, are you there', 'Molty'),
        ('And what do you say, @Molty?', 'Molty'),
        ('MOLTY!', 'Molty 🦞'),
        ('ask  casa   bot for it', 'Casa Bot'),
        ('Molty’ye sor', 'Molty'),
        ('Ёжик, привет', 'ёжик'),
        ('小龙你好', '小龙'),
        ('몰티야 안녕', '몰티'),
      ]) {
        expect(callsByName(text, name), isTrue, reason: '$name: $text');
      }
      for (final (text, name) in [
        ('that is anatomy', 'Ana'),
        ('Moltys are cute', 'Molty'),
        ('a b c', 'A'),
        ('anything', '🦞'),
        ('casa', 'Casa Bot'),
        ('molty_2 joined', 'Molty'),
      ]) {
        expect(callsByName(text, name), isFalse, reason: '$name: $text');
      }
    });

    test('one that is not listed asks the owner only when addressed', () {
      expect(_decide(_message(group: 'g'), {}), Access.askOwner);
      expect(_decide(_message(group: 'g', isForUs: false), {}), Access.drop);
    });

    test('who may write is answered in any group, when addressed', () {
      final settings = {
        'allow_from': ['ana'],
      };
      expect(_decide(_message(group: 'g'), settings), Access.run);
      expect(
        _decide(_message(group: 'g', isForUs: false), settings),
        Access.drop,
      );
      // It opens the group for nobody else.
      expect(
        _decide(_message(group: 'g', from: 'eve'), settings),
        Access.askOwner,
      );
      expect(
        _decide(_message(group: 'g'), {
          ...settings,
          'groups': {
            'g': {'enabled': false},
          },
        }),
        Access.drop,
      );
    });

    test('one that is listed but not turned on is silent', () {
      for (final rules in [
        <String, Object?>{},
        {'enabled': false},
        {'enabled': 1},
      ]) {
        expect(_decide(_message(group: 'g'), group(rules)), Access.drop);
      }
      expect(
        _decide(_message(group: 'g'), {
          'groups': {'g': true},
        }),
        Access.drop,
      );
    });

    test('a message for others is only context, unless told otherwise', () {
      final overheard = _message(group: 'g', isForUs: false);
      expect(_decide(overheard, group({'enabled': true})), Access.contextOnly);
      expect(
        _decide(overheard, group({'enabled': true, 'require_mention': 'no'})),
        Access.contextOnly,
      );
      expect(
        _decide(overheard, group({'enabled': true, 'require_mention': false})),
        Access.run,
      );
      expect(
        _decide(_message(group: 'g'), group({'enabled': true})),
        Access.run,
      );
    });

    test('its list keeps others out, also as context', () {
      final rules = group({
        'enabled': true,
        'allow_from': ['ben'],
      });
      expect(_decide(_message(group: 'g', from: 'ben'), rules), Access.run);
      expect(_decide(_message(group: 'g', from: 'me'), rules), Access.run);
      expect(_decide(_message(group: 'g'), rules), Access.drop);
      expect(_decide(_message(group: 'g', isForUs: false), rules), Access.drop);
    });

    test('an empty list or one of the wrong type means nobody', () {
      for (final list in [<Object?>[], 'ana', 7]) {
        final rules = group({'enabled': true, 'allow_from': list});
        expect(_decide(_message(group: 'g'), rules), Access.drop);
      }
    });
  });

  test('bots and our own messages never reach the agent', () {
    final settings = {
      'allow_from': ['ana', 'bot'],
    };
    expect(_decide(_message(isBot: true), settings), Access.drop);
    expect(_decide(_message(from: 'bot'), settings), Access.drop);
  });

  test('old messages are dropped, in groups much earlier', () {
    final settings = {
      'allow_from': ['ana'],
      'groups': {
        'g': {'enabled': true},
      },
    };
    const hour = Duration(hours: 1);
    const second = Duration(seconds: 1);
    expect(_decide(_message(age: hour * 24), settings), Access.run);
    expect(_decide(_message(age: hour * 24 + second), settings), Access.drop);
    expect(_decide(_message(group: 'g', age: hour), settings), Access.run);
    expect(
      _decide(_message(group: 'g', age: hour + second), settings),
      Access.drop,
    );
  });

  test('buttons and Stop of strangers do not bother the owner', () {
    final event = StopRequested(
      id: '1',
      chat: const ChatRef(id: 'ana', kind: ChatKind.direct),
      sender: const SenderRef(id: 'ana'),
      at: _now,
    );
    expect(_decide(event, {}), Access.drop);
    expect(
      _decide(event, {
        'allow_from': ['ana'],
      }),
      Access.run,
    );
  });

  test('an agent that cannot be read is not the default agent', () {
    expect(ChannelRules.of(const {}).agentId, isNull);
    expect(ChannelRules.of(const {'agent': 7}).agentId, '');
    final rules = ChannelRules.of(const {
      'agent': 'work',
      'groups': {
        'g': {'enabled': true, 'agent': 'home'},
        'h': {'enabled': true},
      },
    });
    ChatRef chat(String id) => ChatRef(id: id, kind: ChatKind.group);
    expect(rules.agentOf(chat('g')), 'home');
    expect(rules.agentOf(chat('h')), 'work');
  });
}
