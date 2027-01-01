import 'package:fc_runtime/src/store/message_store.dart' show MessageDraft;

import '../support/tool_fixture.dart';

/// How `session_search` and the user's own search deal with words that are not
/// all in one message.
void main() {
  late ToolFixture fixture;

  setUp(() => fixture = ToolFixture.create());

  String say(String text, {String? session}) {
    final id = session ?? fixture.session();
    fixture.kernel.store.messages.append(
      id,
      MessageDraft(role: 'user', at: fixture.clock.now(), text: text),
    );
    return id;
  }

  Future<String> search(String query, {String? sessionId}) async =>
      (await fixture.call('session_search', {
        'query': query,
        'session_id': ?sessionId,
      }, CallOptions(sessionId: fixture.session(), by: owner))).text;

  const onlySome = 'Nothing has every word';

  test('finds what was said with other words', () async {
    final plumber = say('My plumber is Horacio, his number is 555-0199.');
    final hotel = say('Reservamos el hotel Miramar para las vacaciones.');
    final osaka = say('我们下个月去大阪旅行，酒店订在难波。');
    final dentist = say('来週の歯医者の予約は火曜日です。');
    for (final (query, chat, isLoose) in [
      ('plumber phone number', plumber, true),
      ("plumber's phone", plumber, true),
      ('who is my plumber?', plumber, true),
      ('plumber OR electrician', plumber, false),
      ('electrician OR plumber AND number', plumber, false),
      ('hotel reserva vacaciones Cádiz', hotel, true),
      ('大阪', osaka, false),
      ('大阪 酒店', osaka, false),
      ('大阪旅行 酒店订在难波', osaka, false),
      ('大阪，机票', osaka, true),
      ('歯医者 予約', dentist, false),
      ('予約', dentist, false),
    ]) {
      final found = await search(query);
      expect(found, contains('match #'), reason: query);
      expect(found, contains(chat), reason: query);
      expect(found.contains(onlySome), isLoose, reason: query);
      final inside = await search(query, sessionId: chat);
      expect(inside, contains('#'), reason: query);
      expect(inside.contains(onlySome), isLoose, reason: query);
    }
  });

  test('a message with every word stands alone', () async {
    final whole = say('The garden fence is green.');
    final some = say('The garden has apples.');
    final found = await search('garden fence');
    expect(found, contains(whole));
    expect(found, isNot(contains(some)));
    expect(found, isNot(contains(onlySome)));
  });

  test('what has the most words comes first', () async {
    say('My phone is new.');
    final best = say('The phone number of the plumber is 555-0199.');
    say('That number is wrong.');
    final found = await search('plumber phone number address');
    expect(found, contains(onlySome));
    expect(found.trim().split('\n')[1], contains(best));
  });

  test('little words alone are no match', () async {
    say('This is my dog.');
    expect(await search('who is my plumber'), contains('No earlier'));
  });

  test('an exact phrase has to be there as it is', () async {
    say('A green fence stands in the garden.');
    expect(await search('"garden fence"'), contains('No earlier'));
    expect(await search('"green fence"'), contains('match #'));
  });

  test('a percent sign is not everything', () async {
    say('大阪');
    expect(await search('大% 阪_'), contains('match #'));
    expect(await search('"大%阪"'), contains('No earlier'));
  });

  test('short words are found in titles too', () {
    final said = say('来週の歯医者の予約は火曜日です。');
    final titled = fixture.session();
    final store = fixture.kernel.store;
    store.sessions.update(titled, {'title': '夏の大阪旅行'});
    final hit = store.search.messages('予約').single;
    expect(hit.session.id, said);
    expect(hit.snippet, '来週の歯医者の>>>予約<<<は火曜日です。');
    expect(store.search.titles('大阪').single.id, titled);
    expect(store.search.titles('大阪 予約'), isEmpty);
    expect(store.search.titles('大阪 予約', anyWord: true).single.id, titled);
    final listed = store.search.sessions(const SessionQuery(text: '旅行'));
    expect(listed.sessions.single.id, titled);
  });

  test('takes whatever somebody types', () {
    say('大阪 - / 100% (a) [b] #1');
    final search = fixture.kernel.store.search;
    for (final query in [
      '大 - / (a [b #1 {c} ^ |',
      '大"-阪" OR OR AND',
      'OR 大',
      List.filled(5000, '大阪').join(' '),
      List.filled(5000, 'word OR').join(' '),
    ]) {
      for (final anyWord in [false, true]) {
        search
          ..messages(query, anyWord: anyWord)
          ..titles(query, anyWord: anyWord)
          ..sessions(SessionQuery(text: query));
      }
    }
  });
}
