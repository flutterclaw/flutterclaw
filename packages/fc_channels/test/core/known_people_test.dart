import 'package:fc_channels/fc_channels.dart';
import 'package:test/test.dart';

import 'support/bench.dart';
import 'support/light.dart';

/// The settings may name somebody by another id than the one they write under,
/// like the number of a person on Signal. On Discord and Slack a private chat has
/// an id of its own. In all of these benches the owner is `me` in the settings.
void main() {
  MessageReceived from(
    Bench bench,
    String id, {
    Set<String> aliases = const {},
    String? name,
    String? chat,
    String? group,
    String text = 'Hi',
  }) => MessageReceived(
    id: bench.channel.nextId(),
    chat: group == null
        ? ChatRef(id: chat ?? id, kind: ChatKind.direct)
        : ChatRef(id: group, kind: ChatKind.group),
    sender: SenderRef(id: id, name: name, handle: name, aliases: aliases),
    at: DateTime.now().toUtc(),
    text: text,
  );

  /// Hands [message] over and waits for the answer.
  Future<void> answered(Bench bench, MessageReceived message) async {
    final before = bench.channel.sent.length;
    await bench.channel.deliver(message);
    await bench.sent(before + 1);
    await bench.until(() => bench.phone.runtime.sessions.active.isEmpty);
  }

  /// The chat that is taken for the one of the owner.
  String? ownersChat(Bench bench) =>
      bench.phone.runtime.deliveries.ownersChat(bench.channel.id)?.chatId;

  Future<void> set(Bench bench, Map<String, Object?> rules) =>
      bench.hub.configure(bench.channel.id, settings: rules);

  group('The chat of the owner is found', () {
    test('when they write under another id', () async {
      final bench = await Bench.open();
      expect(ownersChat(bench), isNull);
      await answered(bench, from(bench, 'u1', aliases: {'me'}));
      await answered(bench, from(bench, 'ana', aliases: {'+1'}));
      expect(ownersChat(bench), 'u1');
      await bench.crash();
      expect(ownersChat(bench), 'u1', reason: 'nobody has written since');
      expect(bench.settings['owners'], ['me'], reason: 'as it was typed');
    });

    test('when they add that id after they have written', () async {
      final bench = await Bench.open(
        rules: {
          'allow_from': ['u1'],
          'owners': null,
        },
      );
      await answered(bench, from(bench, 'u1', aliases: {'+1'}));
      expect(ownersChat(bench), isNull);
      await set(bench, {
        'allow_from': null,
        'owners': ['+1'],
      });
      expect(ownersChat(bench), 'u1');
    });

    test('when their chat has an id of its own, whatever has happened '
        'there', () async {
      final bench = await Bench.open();
      for (var step = 0; step < 12; step++) {
        bench.phone.model.calls('todo_list');
      }
      bench.phone.model.says('All looked at.');
      await answered(bench, from(bench, 'me', chat: 'D1'));
      await answered(bench, from(bench, 'ana', chat: 'D2'));
      expect(ownersChat(bench), 'D1', reason: 'a long answer');

      await answered(bench, from(bench, 'me', chat: 'D1', text: '/new'));
      expect(ownersChat(bench), 'D1', reason: 'a new conversation');
      await bench.crash();
      expect(ownersChat(bench), 'D1', reason: 'a restart');
    });

    test('when messengers change the id they give them', () async {
      final bench = await Bench.open();
      await answered(bench, from(bench, 'me'));
      expect(ownersChat(bench), 'me');
      await answered(bench, from(bench, 'u1', aliases: {'me'}));
      expect(ownersChat(bench), 'u1');
      // They are the same person: the chats count, whichever id is listed.
      await set(bench, {
        'owners': ['u1'],
      });
      expect(ownersChat(bench), 'u1');
    });
  });

  group('Nobody else is taken for the owner:', () {
    test('not who may write, and not by a name', () async {
      final bench = await Bench.open();
      await answered(bench, from(bench, 'ana', aliases: {'+1'}, name: 'me'));
      await answered(bench, from(bench, 'ben', chat: 'D2', name: '@me'));
      expect(ownersChat(bench), isNull);
      await bench.crash();
      expect(ownersChat(bench), isNull);
    });

    test('not who had their id before', () async {
      final bench = await Bench.open(
        rules: {
          'allow_from': ['u1', 'u2'],
          'groups': {
            'g': {'enabled': true},
          },
        },
      );
      await answered(bench, from(bench, 'u1', aliases: {'me'}));
      expect(ownersChat(bench), 'u1');
      // Somebody else has that number now, as the rules for writing see it.
      await answered(bench, from(bench, 'u2', aliases: {'me'}, group: 'g'));
      expect(ownersChat(bench), isNull);
      await answered(bench, from(bench, 'u1'));
      expect(ownersChat(bench), isNull);
      await bench.crash();
      expect(ownersChat(bench), isNull);
      await answered(bench, from(bench, 'u2', aliases: {'me'}));
      expect(ownersChat(bench), 'u2');
    });

    test('not who writes without it by now', () async {
      final bench = await Bench.open(
        rules: {
          'allow_from': ['u1'],
        },
      );
      await answered(bench, from(bench, 'u1', aliases: {'me'}));
      expect(ownersChat(bench), 'u1');
      await answered(bench, from(bench, 'u1', aliases: {'other'}));
      expect(ownersChat(bench), isNull);
    });

    test('not who was let in under an id that others have too', () async {
      final bench = await Bench.open(
        rules: {
          'allow_from': ['+1'],
        },
      );
      await answered(bench, from(bench, 'u1', aliases: {'+1'}));
      await answered(bench, from(bench, 'u2', aliases: {'me'}, chat: 'D2'));
      expect(ownersChat(bench), 'D2');
      await set(bench, {
        'owners': ['nobody'],
      });
      expect(ownersChat(bench), isNull);
    });

    test('and with another account nobody is known', () async {
      final bench = await Bench.open();
      await answered(bench, from(bench, 'me', chat: 'D1'));
      await answered(bench, from(bench, 'me', chat: 'D1', text: '/new'));
      expect(ownersChat(bench), 'D1');
      bench.channel.account = const ChannelAccount(id: 'other', name: '@other');
      await bench.hub.configure(bench.channel.id, secrets: {'token': 'new'});
      expect(ownersChat(bench), isNull);
    });
  });

  test('what waits for a permission is asked again after a restart', () async {
    // Where somebody has several ids there are no buttons.
    final bench = await openWithLight(hasButtons: false);
    bench.phone.model.calls('flash');
    await bench.channel.deliver(from(bench, 'u1', aliases: {'me'}));
    await bench.sent(1);
    await bench.crash();
    await bench.sent(2);
    for (final question in bench.channel.sent) {
      expect(question.target.chatId, 'u1');
      expect(question.text, contains('/approve'));
    }

    bench.phone.model.says('It is on.');
    await bench.channel.deliver(
      from(bench, 'u1', aliases: {'me'}, text: '/approve'),
    );
    await bench.until(() => bench.texts.contains('It is on.'));
    expect(bench.phone.host.tools.calls, hasLength(1));
  });
}
