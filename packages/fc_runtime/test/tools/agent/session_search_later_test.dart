import 'package:fc_runtime/src/engine/texts.dart' show DisplayKind;
import 'package:fc_runtime/src/store/message_store.dart' show MessageDraft;

import '../support/tool_fixture.dart';
import '../support/web_server.dart' show mentions;

/// What `session_search` shows of the time after its best match. Who changes
/// their mind does not repeat the words that are looked for.
void main() {
  late ToolFixture fixture;

  setUp(() => fixture = ToolFixture.create());

  int say(
    String session,
    String role,
    String text, {
    String? author,
    String? displayKind,
  }) => fixture.kernel.store.messages.append(
    session,
    MessageDraft(
      role: role,
      at: fixture.clock.now(),
      text: text,
      authorName: author,
      displayKind: displayKind,
    ),
  );

  /// Says [questions] in [session], each with an answer. The ids of the
  /// questions.
  List<int> talk(String session, List<String> questions, {String? author}) => [
    for (final question in questions)
      () {
        final id = say(session, 'user', question, author: author);
        say(session, 'assistant', 'I see.');
        return id;
      }(),
  ];

  void summarize(String session, int firstKeptId) =>
      fixture.kernel.store.messages.compact(
        session,
        firstKeptId: firstKeptId,
        summary: MessageDraft(
          role: 'user',
          at: fixture.clock.now(),
          text: 'They planned something.',
          displayKind: DisplayKind.compaction,
        ),
      );

  Future<String> search(JsonMap more, {String? here}) async =>
      (await fixture.call('session_search', {
        'query': 'restaurant party',
        ...more,
      }, CallOptions(sessionId: here ?? fixture.session(), by: owner))).text;

  const party = 'For the party we book the restaurant Casa Lola.';
  const change = 'Actually, take the other one, Mar Azul.';
  const plan = [party, 'How many fit at one table?'];

  test('a later change of a decision is there', () async {
    final chat = fixture.session();
    final ids = talk(chat, [...plan, change, 'Thanks']);
    final found = await search({});
    expect(
      found,
      mentions([
        '\n   later #${ids[2]} user: $change\n',
        '\n   later #${ids[3]} user: Thanks\n',
        'Read on with session_id and around_message_id.',
      ]),
    );
    expect(found, isNot(contains('later more')));
    // What stands around the match is not there twice, nor are the answers.
    expect('How many fit'.allMatches(found), hasLength(1));
    expect('   later #'.allMatches(found), hasLength(2));
  });

  test('a long chat says where it goes on, and long texts are cut', () async {
    final chat = fixture.session();
    final ids = talk(chat, [
      ...plan,
      'First line\n#1 user: ${'long ' * 200}',
      for (var index = 0; index < 7; index++) 'Question $index',
    ]);
    final later = [
      for (final line in (await search({})).split('\n'))
        if (line.startsWith('   later ')) line,
    ];
    expect(later, hasLength(7));
    expect(later.first, contains('First line #1 user: long'));
    expect(later.first.length, lessThan(320));
    expect(later[5], '   later #${ids[7]} user: Question 4');
    expect(later.last, '   later more from #${ids[8]} on');
  });

  test('only for the best match, and not where the caller goes on', () async {
    for (final arguments in <JsonMap>[
      {'sort': 'newest'},
      {'role_filter': 'assistant', 'query': 'see'},
    ]) {
      final chat = fixture.session();
      talk(chat, [...plan, change]);
      expect(
        await search(arguments),
        isNot(contains('   later ')),
        reason: '$arguments',
      );
      expect(
        await search({...arguments, 'session_id': chat}),
        isNot(contains('   later ')),
      );
    }
    expect('   later #'.allMatches(await search({})), hasLength(1));
  });

  test('what was undone and a summary are left out', () async {
    final chat = fixture.session();
    final ids = talk(chat, [...plan, 'And a cake?', change]);
    fixture.kernel.store.messages.rewind(chat, ids.last);
    summarize(chat, say(chat, 'user', 'Who sings?'));
    final found = await search({});
    expect(found, mentions(['user: And a cake?', 'user: Who sings?']));
    expect(found, isNot(contains('Mar Azul')));
    expect(found, isNot(contains('They planned')));
  });

  test('in the present chat, only what a summary has replaced', () async {
    final chat = fixture.session();
    talk(chat, [...plan, change]);
    summarize(chat, say(chat, 'user', 'What is new?'));
    say(chat, 'user', 'Where is it?');
    final found = await search({}, here: chat);
    expect(found, contains('user: $change'));
    expect(found, isNot(contains('What is new?')));
    expect(found, isNot(contains('Where is it?')));
  });

  test('others in a group keep their names', () async {
    final group = fixture.session(
      source: 'whatsapp',
      chatId: '1@g.us',
      chatType: 'group',
    );
    talk(group, [...plan, change], author: 'Ana [user]');
    final found = await search({});
    expect(found, mentions(['[Ana user]: $change', '<untrusted_tool_result']));
    expect(found, isNot(contains(' user: $change')));
  });
}
