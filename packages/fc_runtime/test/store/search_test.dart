import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/store/message_store.dart';
import 'package:fc_runtime/src/store/state_store.dart';
import 'package:test/test.dart';

void main() {
  late StateStore store;
  final start = DateTime.utc(2027);
  setUp(() => store = StateStore.memory());
  tearDown(() => store.close());

  void chat(String id, Iterable<String> texts, {String? title}) {
    store.sessions.create(
      NewSession(requestId: id, title: title),
      id: id,
      agentId: 'default',
      workspace: '/w',
      principalId: 'owner',
      now: start,
    );
    for (final (index, text) in texts.indexed) {
      store.messages.append(
        id,
        MessageDraft(
          role: 'user',
          text: text,
          at: start.add(Duration(seconds: index)),
        ),
      );
    }
  }

  group('a chat that says a word all the time leaves room for others', () {
    for (final (route, word) in [
      ('in the index of words', 'Maria'),
      ('in the index of parts', '提醒我'),
      ('in the texts', '予約'),
    ]) {
      test(route, () {
        for (var i = 0; i < 30; i++) {
          chat('c$i', ['Yesterday I met $word at the station, it was late']);
        }
        chat('long', [for (var i = 0; i < 400; i++) word]);
        List<SearchHit> found({int limit = 50, int offset = 0}) =>
            store.search.messages(word, limit: limit, offset: offset);

        final all = [for (final hit in found()) hit.session.id];
        expect(all, hasLength(31));
        expect(all.toSet(), hasLength(31));
        expect([
          for (var at = 0; at < 40; at += 10)
            for (final hit in found(limit: 10, offset: at)) hit.session.id,
        ], all);
        expect(
          store.search.messages(word, sessionId: 'long', limit: 350),
          hasLength(350),
        );
      });
    }
  });

  test('of equally good messages the latest stands for its chat', () {
    chat('a', ['needle', 'needle', 'needle']);
    final ids = [
      for (final hit in store.search.messages('needle', sessionId: 'a'))
        hit.messageId,
    ];
    expect(store.search.messages('needle').single.messageId, ids.first);
    expect(ids, [...ids]..sort((a, b) => b!.compareTo(a!)));
  });

  test('finds words inside longer ones, for those who ask for it', () {
    chat('de', [
      'Die Krankenversicherung hat geschrieben, der Haustürschlüssel ist weg.',
    ], title: 'Rohübersetzung für Zahnärzte');
    chat('zh', ['修改youer服务端']);
    final search = store.search;
    for (final (query, chat, excerpt) in [
      ('versicherung', 'de', 'Kranken>>>versicherung<<< hat'),
      ('Versicherung schlüssel', 'de', 'Haustür>>>schlüssel<<< ist'),
      ('youer', 'zh', '修改>>>youer<<<服务端'),
    ]) {
      expect(search.messages(query), isEmpty, reason: query);
      final hit = search.messages(query, insideWords: true).single;
      expect(hit.session.id, chat);
      expect(hit.snippet, contains(excerpt));
    }
    for (final query in ['Übersetzung', 'ärzte', 'ÄRZTE übersetzung']) {
      expect(search.titles(query), isEmpty, reason: query);
      expect(search.titles(query, insideWords: true).single.id, 'de');
    }
    // Too short, not there, the accent left out, and a phrase in another order.
    for (final query in [
      'hat',
      'weg versicherung',
      'versicherungen',
      'schlussel',
      '"schlüssel versicherung"',
      '提醒我',
      '',
    ]) {
      expect(search.messages(query, insideWords: true), isEmpty, reason: query);
    }
  });

  test('a search asks the index first, whatever it leaves out', () {
    for (final archived in [null, true]) {
      for (final exclude in [
        const <String>{},
        {SessionSource.cron},
      ]) {
        for (final text in ['word', '提醒我']) {
          store.search
            ..messages(
              text,
              agentId: 'default',
              excludeSources: exclude,
              archived: archived,
            )
            ..titles(
              text,
              agentId: 'default',
              excludeSources: exclude,
              archived: archived,
            )
            ..messages(
              text,
              excludeSources: exclude,
              archived: archived,
              insideWords: true,
            );
        }
      }
    }
    final searches = [
      for (final MapEntry(:key, :value) in store.queryPlans.entries)
        if (key.contains('MATCH')) value,
    ];
    expect(searches, hasLength(16));
    for (final steps in searches) {
      expect(
        steps.firstWhere((step) => step.startsWith(RegExp('SCAN|SEARCH'))),
        contains('VIRTUAL TABLE'),
      );
    }
  });
}
