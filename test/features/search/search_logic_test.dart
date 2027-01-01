import 'package:fc_design/fc_design.dart' show FcIcon;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/state/preferences.dart';
import 'package:flutterclaw/features/chats/older_chats.dart';
import 'package:flutterclaw/features/search/matching.dart';
import 'package:flutterclaw/features/search/recent_searches.dart';
import 'package:flutterclaw/features/search/search_desk.dart';
import 'package:flutterclaw/features/search/settings_index.dart';
import 'package:flutterclaw/words/generated/words_en.dart';

import '../../support/app_harness.dart';
import '../chats/paged_feed.dart';

void main() {
  group('words', () {
    List<String> marked(String query, String text) => [
      for (final range in SearchWords(query).rangesIn(text))
        text.substring(range.start, range.end),
    ];

    test('are found without looking at capitals and accents', () {
      expect(SearchWords('são').isIn(['Trip to SAO Paulo']), isTrue);
      expect(marked('munchen', 'Zug nach München'), ['München']);
      expect(marked('ŁÓDŹ', 'Lodz'), ['Lodz']);
    });

    test('are all needed, in any order and any text', () {
      expect(SearchWords('lisbon trip').isIn(['Trip to Lisbon']), isTrue);
      expect(SearchWords('lisbon molty').isIn(['Lisbon', 'Molty']), isTrue);
      expect(SearchWords('lisbon porto').isIn(['Lisbon']), isFalse);
      expect(SearchWords('  ').isIn(['Lisbon']), isFalse);
      expect(SearchWords('a').isIn([null]), isFalse);
    });

    test('of one or two letters only count at the beginning', () {
      expect(marked('is', 'This is Lisbon, isn’t it'), ['is', 'is']);
      expect(marked('isb', 'Lisbon'), ['isb']);
      expect(marked('東', '私は東京'), ['東']);
    });

    test('that overlap are marked once', () {
      expect(marked('back backup', 'Check the backup'), ['backup']);
    });

    test('every letter keeps its place', () {
      for (final text in ['İstanbul', 'ẞ straße', '🇵🇹 São', 'ﬁ', 'Ǆ']) {
        expect(fold(text).length, text.length, reason: text);
      }
    });
  });

  group('recent searches', () {
    late Preferences preferences;
    late RecentSearches recent;
    setUp(() {
      preferences = Preferences.inMemory();
      recent = RecentSearches(preferences);
    });

    test('newest first, without doubles, and only a few', () {
      for (var i = 0; i < 12; i++) {
        recent.add('query number $i${i.isEven ? 'a' : 'b'}');
      }
      recent.add('Lisbon');
      recent.add('  lisbon ');
      expect(recent.all.first, 'lisbon');
      expect(
        recent.all.where((q) => q.toLowerCase() == 'lisbon'),
        hasLength(1),
      );
      expect(recent.all, hasLength(RecentSearches.most));
    });

    test('one that was typed further takes the place of its beginning', () {
      recent
        ..add('lis')
        ..add('lisbon');
      expect(recent.all, ['lisbon']);
    });

    test('a single letter is not kept', () {
      recent.add('l');
      expect(recent.all, isEmpty);
    });

    test('can be forgotten', () {
      recent
        ..add('one')
        ..add('two');
      recent.remove('one');
      expect(recent.all, ['two']);
      recent.clear();
      expect(recent.all, isEmpty);
    });

    test('damaged ones count as none', () {
      preferences.text('search_recent').value = '{"a"';
      expect(recent.all, isEmpty);
    });
  });

  group('settings', () {
    final index = settingsIndex(WordsEn(), isAndroid: true);

    String? first(String query) =>
        findSettings(index, SearchWords(query)).firstOrNull?.entry.title;

    test('are found by their name first, then by what people call them', () {
      expect(first('usage'), 'Usage');
      expect(first('dark'), 'Appearance');
      expect(first('api key'), 'AI account');
      expect(first('telegram'), 'Messengers');
      expect(first('mcp'), 'Connectors');
      expect(first('todoist'), 'Connectors');
      expect(first('backup'), 'Storage and backup');
      expect(first('xyzzy'), isNull);
    });

    test('tell the word that was found, unless the name has it', () {
      final hits = findSettings(index, SearchWords('dark mode'));
      expect(hits.single.by, 'dark mode');
      expect(findSettings(index, SearchWords('voice')).first.by, isNull);
    });

    test('name no company that is not offered in mainland China', () {
      String? firstThere(String query) => findSettings(
        settingsIndex(WordsEn(), isAndroid: true, isInMainlandChina: true),
        SearchWords(query),
      ).firstOrNull?.entry.title;
      expect(first('claude'), 'AI account');
      for (final name in ['claude', 'openai', 'gemini', 'google']) {
        expect(firstThere(name), isNull, reason: name);
      }
      expect(firstThere('openrouter'), 'AI account');
    });

    test('each page is there once, with other words', () {
      expect({for (final entry in index) entry.spot}, hasLength(index.length));
      for (final entry in index) {
        expect(entry.words, isNotEmpty);
        expect(entry.title, isNotEmpty);
      }
      expect(index.map((entry) => entry.icon), everyElement(isA<FcIcon>()));
    });
  });

  group('the desk', () {
    late _SlowFleet fleet;
    late SearchDesk desk;
    setUp(() {
      fleet = _SlowFleet();
      desk = SearchDesk(fleet, pause: const Duration(milliseconds: 20));
    });
    tearDown(() {
      desk.dispose();
      expect(fleet.feeds.where((feed) => !feed.isClosed), isEmpty);
    });

    /// Ends with the time of the test when it never happens.
    Future<void> until(bool Function() hasHappened) async {
      while (!hasHappened()) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
    }

    Future<void> answered() => until(() => desk.found.value != null);

    test('asks once when the user pauses, not for every letter', () async {
      desk
        ..look('l')
        ..look('li')
        ..look('lis');
      expect(desk.isLooking.value, isTrue);
      expect(fleet.asked, isEmpty);
      await until(() => fleet.asked.isNotEmpty);
      expect(fleet.asked, ['lis', 'lis (archived)']);
    });

    test('asks at once when the key for it is pressed', () {
      desk
        ..look('lis')
        ..lookNow();
      expect(fleet.asked, hasLength(2));
      desk.lookNow();
      expect(fleet.asked, hasLength(2));
    });

    test('a late answer to an older question does not come through', () async {
      desk
        ..look('old')
        ..lookNow();
      final old = fleet.feeds.first;
      desk
        ..look('new')
        ..lookNow();
      old.answer(['wrong']);
      await pumpEventQueue();
      expect(desk.found.value, isNull);
      expect(old.isClosed, isTrue);
      fleet.feeds[2].answer(['right']);
      await answered();
      expect(desk.found.value!.query, 'new');
      expect(desk.isLooking.value, isFalse);
    });

    test('keeps what was found until there is something else', () async {
      desk
        ..look('a')
        ..lookNow();
      fleet.feeds.first.answer(['one']);
      await answered();
      desk.look('ab');
      expect(desk.found.value!.query, 'a');
      expect(desk.isLooking.value, isTrue);
      desk.look('a');
      expect(desk.isLooking.value, isFalse);
      desk.look('');
      expect(desk.found.value, isNull);
    });

    test('a page without a hit is no answer when there are more', () async {
      // Fifty runs of a routine that is called like the chat.
      fleet
        ..add(PagedFeed([0, 0, 1]))
        ..add(PagedFeed([0]));
      desk
        ..look('briefing')
        ..lookNow();
      await answered();
      expect(desk.found.value!.chats.state.value.chats, hasLength(1));
      expect(desk.isLooking.value, isFalse);
    });

    test('nothing on many pages is an answer', () async {
      final endless = PagedFeed([0], isEndless: true);
      fleet
        ..add(endless)
        ..add(PagedFeed([0]));
      desk
        ..look('briefing')
        ..lookNow();
      await answered();
      expect(desk.found.value, isNotNull);
      expect(endless.asked, mostEmptyPages);
    });

    test('nothing is only an answer when both lists are through', () async {
      desk
        ..look('a')
        ..lookNow();
      fleet.feeds.first.answer(const []);
      await pumpEventQueue();
      expect(desk.found.value, isNull);
      fleet.feeds.last.answer(const []);
      await answered();
      expect(desk.found.value, isNotNull);
    });
  });
}

final class _SlowFleet implements Fleet {
  final List<_SlowFeed> feeds = [];
  final List<PagedFeed> _next = [];
  final List<String> asked = [];

  /// Gives out [feed] instead of one that waits for its answer.
  void add(PagedFeed feed) => _next.add(feed);

  @override
  ChatFeed chats(ChatFilter filter) {
    asked.add('${filter.query}${filter.archived ? ' (archived)' : ''}');
    if (_next.isNotEmpty) return _next.removeAt(0);
    final feed = _SlowFeed();
    feeds.add(feed);
    return feed;
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _SlowFeed implements ChatFeed {
  bool isClosed = false;

  @override
  final LiveValue<ChatFeedState> state = LiveValue(
    const ChatFeedState(isLoading: true),
  );

  void answer(List<String> ids) => state.value = ChatFeedState(
    chats: [
      for (final id in ids)
        ChatSummary(
          ref: ChatRef(machineId: 'phone', agentId: 'main', chatId: id),
        ),
    ],
  );

  @override
  Future<void> loadMore() async {}

  @override
  Future<void> refresh() async {}

  @override
  void close() => isClosed = true;
}
