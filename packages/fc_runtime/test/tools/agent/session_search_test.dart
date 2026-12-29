import 'package:fc_runtime/src/engine/texts.dart' show DisplayKind;
import 'package:fc_runtime/src/store/message_store.dart' show MessageDraft;

import '../support/tool_fixture.dart';
import '../support/web_server.dart' show mentions;

/// What `session_search` finds of the conversation it is called in, and of a
/// certain time. Chats of messengers go on for months.
void main() {
  late ToolFixture fixture;
  late String chat;

  setUp(() {
    fixture = ToolFixture.create();
    chat = fixture.session(source: 'whatsapp', chatId: '777');
  });

  int say(
    String session,
    String role,
    String text, {
    int daysAgo = 0,
    String? displayKind,
  }) => fixture.kernel.store.messages.append(
    session,
    MessageDraft(
      role: role,
      at: fixture.clock.now().subtract(Duration(days: daysAgo)),
      text: text,
      displayKind: displayKind,
    ),
  );

  /// Puts [summary] in the place of what was said in [session] before [message].
  void summarize(String session, int message, String summary) =>
      fixture.kernel.store.messages.compact(
        session,
        firstKeptId: message,
        summary: MessageDraft(
          role: 'user',
          at: fixture.clock.now(),
          text: summary,
          displayKind: DisplayKind.compaction,
        ),
      );

  Future<String> search(JsonMap arguments, {String? here}) async =>
      (await fixture.call(
        'session_search',
        arguments,
        CallOptions(sessionId: here ?? fixture.session()),
      )).text;

  group('in the conversation itself', () {
    late int told;

    setUp(() {
      told = say(chat, 'user', 'The plumber is called Horacio.', daysAgo: 7);
      say(chat, 'assistant', 'I will think of him.', daysAgo: 7);
      final next = say(chat, 'user', 'How is the weather?');
      summarize(chat, next, 'They talked about a plumber.');
      say(chat, 'user', 'Who is my plumber? I told you last week.');
    });

    test('what a summary has replaced is found', () async {
      final found = await search({'query': 'plumber'}, here: chat);
      expect(
        found,
        mentions([
          chat,
          'before its summary',
          'match #$told (2026-12-28T09:00, user)',
          'Horacio',
        ]),
      );
      // It has been in this conversation before.
      expect(found, isNot(contains('<untrusted_tool_result')));
      expect(
        await search({'query': 'plumber', 'after': '8d'}, here: chat),
        contains('Horacio'),
      );
    });

    test('what the model still sees is not, nor the summary', () async {
      for (final word in ['weather', 'talked']) {
        expect(
          await search({'query': word}, here: chat),
          contains('No earlier conversation'),
          reason: word,
        );
      }
    });

    test('nothing is found if it is left out, or for another time', () async {
      for (final arguments in [
        {
          'exclude_session_ids': [chat],
        },
        {'after': '6d'},
        {'before': '8d'},
      ]) {
        expect(
          await search({'query': 'plumber', ...arguments}, here: chat),
          contains('No earlier conversation'),
          reason: '$arguments',
        );
      }
    });

    test('text of others in it still counts as theirs', () async {
      say(chat, 'tool', '<untrusted_tool_result source="web">Hi');
      expect(
        await search({'query': 'plumber'}, here: chat),
        contains('<untrusted_tool_result'),
      );
    });

    test('a summary is not shown as words of the user', () async {
      final next = say(chat, 'user', 'And now?');
      summarize(chat, next, 'They talked about a plumber again.');
      final found = await search({'query': 'talked'}, here: chat);
      expect(found, contains(', summary): They >>>talked<<<'));
      final inside = await search({'query': 'talked', 'session_id': chat});
      expect(inside, contains(' summary: They >>>talked<<<'));
    });
  });

  group('a time', () {
    late String other;

    setUp(() {
      say(chat, 'user', 'Good morning', daysAgo: 90);
      say(chat, 'user', 'The plumber costs 90 euros.', daysAgo: 60);
      say(chat, 'user', 'The plumber is called Horacio.', daysAgo: 2);
      other = fixture.session();
      say(other, 'user', 'A plumber or two', daysAgo: 30);
    });

    test('is that of the message, not of the conversation', () async {
      final week = await search({'query': 'plumber', 'after': '7d'});
      expect(week, contains('Horacio'));
      expect(week, contains('2027-01-02'), reason: 'when it was said');
      expect(week, isNot(contains(other)));
      final earlier = await search({'query': 'plumber', 'before': '45d'});
      expect(earlier, contains('match'));
      expect(earlier, mentions(['90 euros']));
    });

    test('of a long conversation does not hide the others', () async {
      for (var i = 0; i < 320; i++) {
        say(chat, 'user', 'plumber');
      }
      expect(await search({'query': 'plumber'}, here: chat), contains(other));
    });

    test('orders the conversations', () async {
      List<int> places(String text) => [
        text.indexOf('- $chat'),
        text.indexOf('- $other'),
      ];
      final newest = places(
        await search({'query': 'plumber', 'sort': 'newest', 'after': '45d'}),
      );
      expect(newest.first, lessThan(newest.last));
      final oldest = places(
        await search({'query': 'plumber', 'sort': 'oldest', 'after': '45d'}),
      );
      expect(oldest.last, lessThan(oldest.first));
    });

    test('is named when nothing was said in it', () async {
      final none = await search({'query': 'plumber', 'after': '1d'});
      expect(none, mentions(['No earlier conversation', 'without after']));
      expect(
        await search({'query': 'submarine'}),
        isNot(contains('without after')),
      );
    });

    test('also counts for a conversation that only its name fits', () async {
      fixture.kernel.store.sessions.update(other, const {
        'title': 'Horacio and his brother',
      });
      expect(await search({'query': 'brother'}), contains(other));
      expect(
        await search({'query': 'brother', 'before': '45d'}),
        contains('No earlier conversation'),
      );
    });
  });
}
