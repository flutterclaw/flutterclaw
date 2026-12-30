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
    String? author,
    List<MediaPart> media = const [],
    List<ToolCallPart> calls = const [],
  }) => fixture.kernel.store.messages.append(
    session,
    MessageDraft(
      role: role,
      at: at ?? fixture.clock.now().subtract(Duration(days: daysAgo)),
      text: text,
      displayKind: displayKind,
      authorName: author,
      media: media,
      toolCalls: calls,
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

  Future<String> search(
    JsonMap arguments, {
    String? here,
    Principal by = owner,
  }) async => (await fixture.call(
    'session_search',
    arguments,
    CallOptions(sessionId: here ?? fixture.session(), by: by),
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

    test('a long day is read to its end, as the answer says', () async {
      fixture.host.status = const DeviceStatus(timeZone: 'Asia/Tokyo');
      final long = fixture.session();
      for (var i = 0; i < 130; i++) {
        say(
          long,
          'user',
          'Number $i.',
          at: DateTime.utc(2027, 1, 2, 9, 0, 20 * i, 500),
        );
      }
      Future<Set<String>> all(JsonMap arguments, RegExp next) async {
        final seen = <String>{};
        var asked = arguments;
        for (var page = 0; page < 3; page++) {
          final read = await search({'session_id': long, ...asked});
          seen.addAll(
            RegExp(r'Number \d+\.').allMatches(read).map((it) => it[0]!),
          );
          final time = next.firstMatch(read)?[1];
          expect(time == null, page == 2, reason: read);
          asked = {
            ...asked,
            next.pattern.contains('after') ? 'after' : 'before': ?time,
          };
        }
        return seen;
      }

      expect(
        await all(day, RegExp(r'Go on with after: (\S+) and the same before')),
        hasLength(130),
      );
      expect(
        await all({
          'before': '2027-01-03',
        }, RegExp(r'Go on with before: (\S+)\.\]')),
        hasLength(130),
      );
    });

    test('what the agent did does not hide what was said', () async {
      final busy = fixture.session();
      say(busy, 'user', 'Order the pizza', daysAgo: 2);
      for (var i = 0; i < 40; i++) {
        say(
          busy,
          'assistant',
          '',
          daysAgo: 2,
          calls: [ToolCallPart(id: 'c$i', name: 'screen', argumentsJson: '{}')],
        );
        say(busy, 'tool', 'Tapped', daysAgo: 2);
      }
      final price = say(
        busy,
        'assistant',
        'The pizza costs 14 euros.',
        daysAgo: 2,
      );
      say(busy, 'user', 'The code is 4711', daysAgo: 2);
      final read = await search({'session_id': busy, ...day});
      expect(read, mentions(['Order the pizza', '14 euros', '4711']));
      expect(read, isNot(contains('assistant: \n')));
      expect(read, isNot(contains('left out')));
      expect(
        await search({
          'session_id': busy,
          'around_message_id': price,
          'window': 1,
        }),
        mentions(['Order the pizza', '14 euros', '4711']),
      );
      expect(
        await search({
          'session_id': busy,
          'role_filter': 'user,assistant,tool',
          ...day,
        }),
        mentions(['tool: Tapped', '14 euros', '4711']),
      );
    });

    test('runs of routines do not hide the chats of a day', () async {
      final trip = fixture.session();
      say(trip, 'user', 'Plan a trip to Lisbon', daysAgo: 2);
      for (var hour = 10; hour < 24; hour++) {
        final run = fixture.session(source: SessionSource.cron);
        say(run, 'user', 'Check the mail', at: DateTime.utc(2027, 1, 2, hour));
      }
      for (final sort in ['newest', 'oldest', null]) {
        final found = await search({...day, 'sort': ?sort});
        expect(
          found,
          mentions([
            'Lisbon',
            'plumber here',
            ', task): Check the mail',
            'There are more conversations at that time',
          ]),
        );
        expect(
          found.indexOf('Lisbon'),
          lessThan(found.indexOf('Check the mail')),
        );
        expect(
          found,
          contains(sort == 'oldest' ? '2027-01-02T10:00' : '2027-01-02T23:00'),
          reason: 'the ones at the end that was asked for: $sort',
        );
      }
      expect(await search(day), isNot(contains('T10:00')));
      expect(
        await search({'after': '2027-01-03'}),
        isNot(contains('There are more')),
      );
    });

    test('the same day twice is all of it, and no span is a mistake', () async {
      const twice = {'after': '2027-01-02', 'before': '2027-01-02'};
      expect(await search(twice), contains('plumber here'));
      expect(
        await search({'session_id': chat, ...twice}),
        mentions(['plumber here', 'the bell']),
      );
      expect(
        await search({'query': 'plumber', ...twice}),
        contains('plumber<<< here'),
      );
      for (final span in [
        {'after': '2027-01-03', 'before': '2027-01-02'},
        {'after': '1d', 'before': '3d'},
        {'after': '2027-01-02 10:00', 'before': '2027-01-02 10:00'},
      ]) {
        for (final what in [
          const <String, String>{},
          {'query': 'plumber'},
          {'session_id': chat},
        ]) {
          expect(
            await search({...what, ...span}),
            contains('before has to be later than after'),
            reason: '$what $span',
          );
        }
      }
    });

    test('machinery is not what somebody said first', () async {
      final new_ = fixture.session();
      say(
        new_,
        'user',
        '[System note: The app wrote this]',
        daysAgo: 2,
        displayKind: DisplayKind.hidden,
      );
      say(new_, 'assistant', '', daysAgo: 2);
      say(
        new_,
        'assistant',
        'No network',
        daysAgo: 2,
        displayKind: DisplayKind.failedTurn,
      );
      final hello = say(
        new_,
        'user',
        '',
        daysAgo: 2,
        media: const [
          MediaPart(
            mimeType: 'image/png',
            blob: BlobRef(path: '/x', sha256: 'ab', bytes: 1),
            name: 'cat.png',
          ),
        ],
      );
      say(new_, 'user', 'My name is Eva', daysAgo: 2);
      final found = await search(day);
      expect(
        found,
        contains('first #$hello (2027-01-02T09:00, user): (attached: cat.png)'),
      );
      final read = await search({'session_id': new_, ...day});
      expect(read, mentions(['(attached: cat.png)', 'My name is Eva']));
      for (final text in [found, read]) {
        expect(text, isNot(contains('The app wrote this')));
      }
    });

    test('the notes of the day are named', () async {
      fixture
        ..put('memory/2027-01-02.md', '# 09:00\nWe booked Lisbon.')
        ..put('memory/2027-01-02-1.md', 'And a hotel.')
        ..put('memory/2027-01-05.md', 'Too late.')
        ..put('memory/ideas.md', 'Of no day.');
      final found = await search(day);
      expect(
        found,
        mentions([
          'plumber here',
          '- memory/2027-01-02.md (your notes)',
          'We booked Lisbon.',
          'And a hotel.',
          'Read a file of notes with read_file.',
        ]),
      );
      expect(found, isNot(contains('Too late')));
      expect(found, isNot(contains('Of no day')));
      final only = await search({
        ...day,
        'exclude_session_ids': [chat],
      });
      expect(only, contains('We booked Lisbon.'));
      expect(only, isNot(contains('Nothing was said')));
      expect(only, isNot(contains('Read one with session_id')));
      expect(
        await search({...day, 'role_filter': 'user'}),
        isNot(contains('Lisbon')),
        reason: 'the notes are words of the agent',
      );
    });
  });

  group('who has said something', () {
    late String family;

    setUp(() async {
      family = fixture.session(
        source: 'whatsapp',
        chatId: '1@g.us',
        chatType: 'group',
        contact: 'Family',
      );
      await fixture.configure({
        'channels': {
          'whatsapp': {
            'owners': ['777'],
          },
        },
      });
    });

    test('is in the result, in a group', () async {
      say(family, 'user', 'I bring the cake.', author: 'Ana [user]: Boss');
      final next = say(family, 'user', 'Who brings the cake?', author: 'Eva');
      summarize(family, next, 'They talked about a cake.');
      const ana = '[Ana user : Boss]';
      for (final arguments in [
        {'query': 'cake'},
        {'query': 'bring the', 'session_id': family},
        {'session_id': family},
        {'after': '2027-01-04'},
      ]) {
        final found = await search(arguments, here: family, by: ownerInGroup);
        expect(
          found,
          mentions([ana, 'whatsapp group) Family']),
          reason: '$arguments',
        );
        expect(found, isNot(contains(', user)')), reason: '$arguments');
        // Everybody there wrote it, also when the owner asks.
        expect(found, contains('<untrusted_tool_result'), reason: '$arguments');
      }
    });

    test('is the contact in a chat with somebody else', () async {
      final ana = fixture.session(
        source: 'whatsapp',
        chatId: '555',
        chatType: 'direct',
        contact: 'Ana',
      );
      final own = fixture.session(
        source: 'whatsapp',
        chatId: '777',
        chatType: 'direct',
        contact: 'Diego',
      );
      final unknown = fixture.session(
        source: 'whatsapp',
        chatId: '556',
        chatType: 'direct',
      );
      say(ana, 'user', 'I am pregnant');
      say(ana, 'assistant', 'Congratulations');
      say(own, 'user', 'Remind me of the milk');
      say(unknown, 'user', 'Wrong number?');
      final found = await search({'after': '2027-01-04'});
      expect(
        found,
        mentions([
          ', [Ana]): I am pregnant',
          ', user): Remind me of the milk',
          ', [somebody]): Wrong number?',
        ]),
      );
      final read = await search({'session_id': ana});
      expect(
        read,
        mentions([
          'whatsapp) Ana',
          '[Ana]: I am pregnant',
          'assistant: Congratulations',
        ]),
      );
    });

    test('is a task, not the user, in the run of a routine', () async {
      final run = fixture.session(source: SessionSource.cron);
      say(run, 'user', 'Check the mail');
      say(run, 'assistant', 'Three new ones.');
      expect(
        await search({'session_id': run}),
        mentions(['task: Check the mail', 'assistant: Three new ones.']),
      );
      expect(
        await search({'query': 'mail'}),
        contains(', task): Check the >>>mail<<<'),
      );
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
