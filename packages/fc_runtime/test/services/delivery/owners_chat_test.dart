import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/store/message_store.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../support/fixture.dart';

/// Which chat of a messenger is the one with the user. What goes there is not
/// meant for anybody else.
void main() {
  late Fixture f;
  late FakeChannels messenger;

  setUp(() async {
    f = Fixture.create();
    f.kernel.channels = messenger = FakeChannels(id: 'signal');
    await f.config.patch({
      'channels': {
        'signal': {
          'owners': ['+1'],
          'allow_from': ['+2'],
        },
      },
    });
  });

  Future<void> submit(SessionRecord chat, String id, {required Principal by}) =>
      f.prompts.submit(
        PromptSubmission(sessionId: chat.id, submissionId: id, text: 'Hi'),
        by: by,
      );

  /// A private chat, the newest one, in which [person] has written.
  Future<SessionRecord> writes(String person, {String? chatId}) async {
    f.clock.advance(const Duration(minutes: 1));
    final by = Principal(id: 'signal:$person', surface: Surface.directMessage);
    final place = chatId ?? person;
    final chat = await f.sessions.create(
      NewSession(
        requestId: 'signal:$place',
        key: 'agent:default:signal:direct:$place',
        source: 'signal',
        chatId: place,
        chatType: 'direct',
      ),
      by: by,
    );
    await submit(chat, 'first-$place', by: by);
    return chat;
  }

  String? ownersChat({Set<String>? among}) =>
      f.deliveries.ownersChat('signal', among: among)?.chatId;

  test('it is found by every id that the messenger knows them by', () async {
    await writes('uuid-1');
    await writes('uuid-2');
    expect(ownersChat(), isNull);
    final asked = <Set<String>?>[];
    messenger.onIdsOf = (people) {
      asked.add(people);
      if (people == null) return {'+1', 'uuid-1'};
      return people.contains('+2') ? {'+2', 'uuid-2'} : people;
    };
    expect(ownersChat(), 'uuid-1');
    // One of their accounts, whoever that is.
    expect(ownersChat(among: {'+2'}), 'uuid-2');
    expect(ownersChat(among: {'+3'}), isNull);
    expect(asked, [
      null,
      {'+2'},
      {'+3'},
    ]);
  });

  test('without the messengers the settings count as they are', () async {
    await writes('+1');
    await writes('+2');
    f.kernel.channels = null;
    expect(ownersChat(), '+1');
    expect(ownersChat(among: {'+2'}), '+2');
  });

  test(
    'where a chat has an id of its own, whoever wrote there tells',
    () async {
      final chat = await writes('+1', chatId: 'D1');
      await writes('+2', chatId: 'D2');
      expect(ownersChat(), 'D1');

      // A long answer, and what the user writes into that chat from the app.
      for (var i = 0; i < 40; i++) {
        f.kernel.store.messages.append(
          chat.id,
          MessageDraft(role: 'assistant', text: '$i', at: f.clock.now()),
        );
      }
      expect(ownersChat(), 'D1');
      await submit(chat, 'from-the-app', by: Principal.owner);
      expect(ownersChat(), 'D1');

      // It is another person who has it now.
      await submit(
        chat,
        'second',
        by: const Principal(id: 'signal:+2', surface: Surface.directMessage),
      );
      expect(ownersChat(), isNull);
    },
  );

  test('nobody is the owner who is not named', () async {
    await writes('+2');
    await f.config.patch({
      'channels': {
        'signal': {'owners': null},
      },
    });
    expect(ownersChat(), isNull);
    messenger.onIdsOf = (_) => {};
    expect(ownersChat(), isNull);
  });
}
