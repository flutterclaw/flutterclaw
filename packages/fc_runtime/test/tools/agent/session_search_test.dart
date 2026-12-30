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
    DateTime? at,
    String? displayKind,
  }) => fixture.kernel.store.messages.append(
    session,
    MessageDraft(
      role: role,
      at: at ?? fixture.clock.now().subtract(Duration(days: daysAgo)),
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
      expect(inside, contains(', summary): They >>>talked<<<'));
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

  group('a day is one where the user is', () {
    void live(String zone) =>
        fixture.host.status = DeviceStatus(timeZone: zone);

    setUp(() => live('America/Argentina/Buenos_Aires'));

    test('for what was said in the evening', () async {
      say(
        chat,
        'user',
        'The plumber is called Horacio.',
        at: DateTime.utc(2027, 1, 4, 1, 30),
      );
      for (final arguments in [
        {'after': '2027-01-03', 'before': '2027-01-04'},
        {'after': '2027-01-03 22:00', 'before': '2027-01-03 23:00'},
        {'after': '2027-01-04T01:00Z'},
        const <String, String>{},
      ]) {
        expect(
          await search({'query': 'plumber', ...arguments}),
          mentions([
            'Horacio',
            '2027-01-03T22:30',
            'Times are in America/Argentina/Buenos_Aires.',
          ]),
          reason: '$arguments',
        );
      }
      expect(
        await search({'query': 'plumber', 'after': '2027-01-04'}),
        contains('No earlier conversation'),
      );
      live('Asia/Tokyo');
      expect(
        await search({'query': 'plumber', 'after': '2027-01-04'}),
        contains('2027-01-04T10:30'),
      );
    });

    test('for the notes of a day', () async {
      fixture.put('memory/2027-01-03.md', 'The plumber is called Horacio.');
      for (final zone in [
        'America/Argentina/Buenos_Aires',
        'UTC',
        'Asia/Tokyo',
      ]) {
        live(zone);
        Future<String> notes(JsonMap arguments) =>
            search({'query': 'plumber', ...arguments});
        for (final arguments in [
          {'after': '2027-01-03', 'before': '2027-01-04'},
          {'after': '2027-01-03 15:00'},
          {'before': '2027-01-03 15:00'},
        ]) {
          expect(
            await notes(arguments),
            contains('memory/2027-01-03.md'),
            reason: '$zone $arguments',
          );
        }
        for (final arguments in [
          {'after': '2027-01-04'},
          {'before': '2027-01-03'},
        ]) {
          expect(
            await notes(arguments),
            contains('No earlier conversation'),
            reason: '$zone $arguments',
          );
        }
      }
    });
  });

  group('without words', () {
    const day = {'after': '2027-01-02', 'before': '2027-01-03'};
    late String other;
    late int first;

    setUp(() {
      say(chat, 'user', 'Good morning', daysAgo: 3);
      first = say(chat, 'user', 'Is the plumber here?', daysAgo: 2);
      say(chat, 'assistant', 'He has rung the bell.', daysAgo: 2);
      final next = say(chat, 'user', 'How much was it?', daysAgo: 1);
      summarize(chat, next, 'They talked about a plumber.');
      other = fixture.session();
      say(other, 'user', 'A joke, please', daysAgo: 1);
    });

    test('the conversations of a day are listed', () async {
      final found = await search(day);
      expect(
        found,
        mentions([
          chat,
          'first #$first (2027-01-02T09:00, user): Is the plumber here?',
        ]),
      );
      expect(found, isNot(contains(other)));
      expect(await search(day, here: chat), contains('(this one)'));
      expect(await search({'after': '2027-01-02'}), mentions([chat, other]));
      expect(
        await search({
          'after': '2027-01-02',
          'exclude_session_ids': [chat],
        }),
        isNot(contains(chat)),
      );
      expect(
        await search({'before': '2026-01-01'}),
        contains('Nothing was said at that time'),
      );
    });

    test('one of them is read for that day', () async {
      final read = await search({'session_id': chat, ...day});
      expect(read, mentions(['[2027-01-02]', 'plumber here', 'the bell']));
      expect(read, isNot(contains('Good morning')));
      expect(read, isNot(contains('How much')));
      final all = await search({'session_id': chat});
      expect(
        all,
        mentions(['[2027-01-01]', 'Good morning', '[2027-01-03]', 'How much']),
      );
      expect(
        await search({'session_id': other, ...day}),
        contains('Nothing was said in this conversation at that time'),
      );
    });

    test('a long day is read from its beginning', () async {
      final long = fixture.session();
      for (var i = 0; i < 70; i++) {
        say(long, 'user', 'Number $i', daysAgo: 2);
      }
      final read = await search({'session_id': long, ...day});
      expect(read, mentions(['Number 0', 'Number 59', 'Later messages']));
      expect(read, isNot(contains('Number 60')));
      final end = await search({'session_id': long, 'before': '2027-01-03'});
      expect(end, mentions(['Number 10', 'Number 69', 'Earlier messages']));
      expect(end, isNot(contains('Number 9\n')));
    });
  });

  test('a match inside of a conversation has its time', () async {
    say(chat, 'user', 'The plumber costs 90 euros.', daysAgo: 60);
    say(chat, 'user', 'The plumber is called Horacio.', daysAgo: 2);
    final arguments = {'session_id': chat, 'query': 'plumber'};
    final all = await search({...arguments, 'sort': 'oldest'});
    expect(all, mentions(['(2026-11-05T09:00, user)', '(2027-01-02T09:00']));
    expect(all.indexOf('euros'), lessThan(all.indexOf('Horacio')));
    final week = await search({...arguments, 'after': '7d'});
    expect(week, contains('Horacio'));
    expect(week, isNot(contains('euros')));
    expect(
      await search({...arguments, 'before': '90d'}),
      contains('No matches in this conversation at that time'),
    );
  });
}
