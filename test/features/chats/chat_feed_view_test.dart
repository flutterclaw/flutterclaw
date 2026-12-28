import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show Consumer;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/chats/chat_deeds.dart';
import 'package:flutterclaw/features/chats/chat_feed_view.dart';
import 'package:flutterclaw/features/chats/chat_row.dart';
import 'package:flutterclaw/features/chats/older_chats.dart';

import '../../support/app_harness.dart';
import 'paged_feed.dart';

void main() {
  // Made inside of each test: what is made in setUp lives outside of its time,
  // and its streams would never arrive.
  TestApp? made;
  TestApp app() => made ??= TestApp()..fillWithSamples();
  late _Feed feed;
  setUp(() {
    made = null;
    feed = _Feed();
  });

  Future<void> show(
    WidgetTester tester, {
    ChatFeed? other,
    List<Machine>? machines,
  }) => app().pump(
    tester,
    settle: false,
    home: Consumer(
      builder: (context, ref, _) => FcPage(
        title: 'Chats',
        slivers: [
          ChatsSliver(
            other ?? feed,
            machines: machines ?? app().fleet.machines.value,
            deeds: ChatDeeds(context, ref),
            empty: const Text('nobody'),
          ),
        ],
      ),
    ),
  );

  List<ChatSummary> some(int count) => [
    for (var i = 0; i < count; i++)
      ChatSummary(
        ref: ChatRef(machineId: 'phone', agentId: 'default', chatId: 'c$i'),
        title: 'Chat $i',
        lastActiveAt: app().now,
      ),
  ];

  testWidgets('shows gray shapes only when loading takes a while', (
    tester,
  ) async {
    feed.state.value = const ChatFeedState(isLoading: true);
    await show(tester);
    expect(find.text('nobody'), findsNothing);
    await tester.pump(const Duration(seconds: 1));
    feed.state.value = const ChatFeedState();
    await tester.pumpAndSettle();
    expect(find.text('nobody'), findsOne);
  });

  testWidgets('a list that cannot be loaded says why, and tries again', (
    tester,
  ) async {
    feed.state.value = const ChatFeedState(
      trouble: Trouble(TroubleKind.unreachable),
    );
    await show(tester);
    await tester.pumpAndSettle();
    expect(find.text('nobody'), findsNothing);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(feed.refreshed, 1);
  });

  testWidgets('a machine that lists a chat several times breaks nothing', (
    tester,
  ) async {
    final chats = some(2);
    feed.state.value = ChatFeedState(chats: [...chats, chats.first]);
    await show(tester);
    await tester.pumpAndSettle();
    for (var times = 2; times < 5; times++) {
      feed.state.value = ChatFeedState(
        chats: [for (var i = 0; i < times; i++) chats.first, ...chats],
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Chat 0'), findsOne);
      expect(find.text('Chat 1'), findsOne);
    }
  });

  testWidgets('a chat that changes builds its own row and no other', (
    tester,
  ) async {
    final chats = some(10);
    feed.state.value = ChatFeedState(chats: chats);
    await show(tester);
    await tester.pumpAndSettle();
    final built = <String?>[];
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget case ChatRow(:final chat)) built.add(chat.title);
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    feed.state.value = ChatFeedState(
      chats: [
        for (final chat in chats)
          if (chat.title == 'Chat 3')
            ChatSummary(
              ref: chat.ref,
              title: 'The garden',
              lastActiveAt: chat.lastActiveAt,
            )
          else
            chat,
      ],
    );
    await tester.pumpAndSettle();
    expect(built, ['The garden']);

    // What a row says about the time is true in all of them.
    expect(find.text('Now'), findsWidgets);
    app().now = app().now.add(const Duration(minutes: 2));
    feed.state.value = ChatFeedState(chats: some(10).take(9).toList());
    await tester.pumpAndSettle();
    app().now = app().now.add(const Duration(minutes: 2));
    feed.state.value = ChatFeedState(
      chats: feed.state.value.chats.take(8).toList(),
    );
    await tester.pumpAndSettle();
    debugOnRebuildDirtyWidget = null;
    expect(find.text('Now'), findsNothing);
  });

  testWidgets('every time is looked at again when the user comes back', (
    tester,
  ) async {
    final chats = some(3);
    feed.state.value = ChatFeedState(chats: chats);
    await show(tester);
    await tester.pumpAndSettle();
    final built = <String?>[];
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget case ChatRow(:final chat)) built.add(chat.title);
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    // The phone may be in another time zone now.
    for (final state in const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
    debugOnRebuildDirtyWidget = null;
    expect(built, unorderedEquals([for (final chat in chats) chat.title]));
  });

  testWidgets('rows learn what can be done when their machine connects', (
    tester,
  ) async {
    feed.state.value = ChatFeedState(chats: some(2));
    final phone = app().machine;
    final known = phone.info.value;
    phone.info.value = known.copyWith(abilities: const {});
    await show(tester);
    await tester.pumpAndSettle();
    List<FcAction> menu() =>
        tester.widget<FcPlainRow>(find.byType(FcPlainRow).first).menu;
    expect(menu(), isEmpty);
    phone.info.value = known;
    await tester.pumpAndSettle();
    expect(menu(), isNotEmpty);
  });

  testWidgets('older chats that cannot be loaded are not asked for again and '
      'again', (tester) async {
    feed
      ..state.value = ChatFeedState(chats: some(3), hasMore: true)
      ..trouble = const Trouble(TroubleKind.unreachable);
    await show(tester);
    await tester.pumpAndSettle();
    expect(feed.loaded, 1);
    expect(find.text('Chat 0'), findsOne);
    expect(find.text('Older chats can’t be loaded.'), findsOne);
    feed.trouble = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(feed.loaded, 2);
    expect(find.text('Older chats can’t be loaded.'), findsNothing);
  });

  testWidgets('does not claim that there is nothing while it cannot know', (
    tester,
  ) async {
    feed.state.value = const ChatFeedState(isFromCache: true);
    await show(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('nobody'), findsNothing);
    app().studio.link.value = const LinkBlocked(Trouble(TroubleKind.signedOut));
    await tester.pumpAndSettle();
    expect(find.text('nobody'), findsNothing);
    expect(find.text('Nothing to show'), findsOne);
  });

  testWidgets('a machine that is not shown does not matter', (tester) async {
    app().studio.link.value = const LinkBlocked(Trouble(TroubleKind.signedOut));
    feed.state.value = ChatFeedState(
      chats: some(1),
      trouble: const Trouble(TroubleKind.timeout),
    );
    await show(tester, machines: [app().machine]);
    await tester.pumpAndSettle();
    expect(find.text('That took too long.'), findsOne);
  });

  testWidgets('times go on while nothing else happens', (tester) async {
    feed.state.value = ChatFeedState(chats: some(1));
    await show(tester);
    await tester.pumpAndSettle();
    expect(find.text('Now'), findsOne);
    expect(find.text('Today'), findsOne);
    app().now = app().now.add(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1, seconds: 1));
    expect(find.text('Now'), findsNothing);
    app().now = DateTime(2026, 3, 19);
    await tester.pump(const Duration(hours: 15));
    await tester.pumpAndSettle();
    expect(find.text('Yesterday'), findsWidgets);
    expect(find.text('Today'), findsNothing);
  });

  testWidgets('a refresh that fails is not passed over in silence', (
    tester,
  ) async {
    final pages = PagedFeed([1], at: app().now)
      ..failure = const Trouble(TroubleKind.timeout);
    await show(tester, other: pages);
    await tester.pumpAndSettle();
    final page = tester.element(find.byType(ChatsSliver));
    unawaited(refreshChats(page, pages));
    await tester.pumpAndSettle();
    expect(find.text('That took too long.').hitTestable(), findsNWidgets(2));
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('no line follows the last chat of a day on iOS', (tester) async {
    final chats = some(2);
    feed.state.value = ChatFeedState(
      chats: [
        chats.first,
        chats.last,
        ChatSummary(
          ref: const ChatRef(machineId: 'phone', agentId: 'a', chatId: 'old'),
          title: 'Old',
          lastActiveAt: app().now.subtract(const Duration(days: 1)),
        ),
      ],
    );
    await show(tester);
    await tester.pumpAndSettle();
    final rows = tester.widgetList<FcPlainRow>(find.byType(FcPlainRow));
    expect([for (final row in rows) row.last], [false, true, true]);
  });

  testWidgets('goes on by itself when the first pages have nothing', (
    tester,
  ) async {
    final pages = PagedFeed([0, 0, 0, 2]);
    await show(tester, other: pages);
    await tester.pumpAndSettle();
    expect(pages.asked, 3);
    expect(find.text('Chat 1'), findsOne);
    expect(find.text('nobody'), findsNothing);
  });

  testWidgets('asks a machine that promises more than it has only when the '
      'user wants it', (tester) async {
    final pages = PagedFeed([3], isEndless: true);
    await show(tester, other: pages);
    await tester.pumpAndSettle();
    expect(pages.asked, mostEmptyPages);
    expect(find.byType(FcSpinner), findsNothing);
    await tester.tap(find.text('Show older chats'));
    await tester.pumpAndSettle();
    expect(pages.asked, 2 * mostEmptyPages);
  });

  testWidgets('says that nothing fits so far, and not that there is nothing', (
    tester,
  ) async {
    await show(tester, other: PagedFeed([0], isEndless: true));
    await tester.pumpAndSettle();
    expect(find.text('Nothing among your latest chats.'), findsOne);
    expect(find.text('nobody'), findsNothing);
  });

  testWidgets('without a connection older chats cannot be loaded', (
    tester,
  ) async {
    app().studio.link.value = const LinkBlocked(Trouble(TroubleKind.signedOut));
    await show(tester, other: PagedFeed([3], isEndless: true));
    await tester.pumpAndSettle();
    expect(find.text('Older chats can’t be loaded.'), findsOne);
  });
}

final class _Feed implements ChatFeed {
  int loaded = 0;
  int refreshed = 0;
  Trouble? trouble;

  @override
  final LiveValue<ChatFeedState> state = LiveValue(const ChatFeedState());

  @override
  Future<void> loadMore() async {
    loaded++;
    final chats = state.value.chats;
    state.value = ChatFeedState(chats: chats, hasMore: true, isLoading: true);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    state.value = ChatFeedState(
      chats: chats,
      hasMore: trouble != null,
      trouble: trouble,
    );
  }

  @override
  Future<void> refresh() async => refreshed++;

  @override
  void close() {}
}
