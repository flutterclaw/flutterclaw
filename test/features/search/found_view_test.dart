import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/chats/older_chats.dart';
import 'package:flutterclaw/features/search/result_news.dart';

import '../../support/app_harness.dart';
import '../chats/paged_feed.dart';
import 'found_help.dart';

/// What the page says about lists that are long, fail or never end.
void main() {
  testWidgets('more hits come when the end is reached, not before', (
    tester,
  ) async {
    final chats = PagedFeed([50, 50, 3]);
    await tester.showFound(chats);
    expect(chats.asked, 0);
    await tester.fling(find.text('Chat 3'), const Offset(0, -6000), 9000);
    await tester.pumpAndSettle();
    expect(chats.asked, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('more hits that fail are not asked for again and again', (
    tester,
  ) async {
    final chats = PagedFeed([3, 3])..failure = const Trouble(TroubleKind.busy);
    await tester.showFound(chats);
    expect(chats.asked, 1);
    expect(find.text('Chat 2', findRichText: true), findsOne);
    expect(find.text('Older chats can’t be loaded.'), findsOne);
    expect(find.text('Some chats couldn’t be searched.'), findsNothing);
    chats.failure = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(chats.asked, 2);
    expect(find.text('Chat 5', findRichText: true), findsOne);
  });

  for (final (isCut, said) in [
    (true, 'At least 3 results'),
    (false, '3 results'),
  ]) {
    testWidgets('a full answer is not told as all there is: $said', (
      tester,
    ) async {
      await tester.showFound(PagedFeed([3], isCut: isCut));
      expect(tester.getSemantics(find.byType(ResultNews)).label, said);
      expect(find.text('Chat 2', findRichText: true), findsOne);
    });
  }

  testWidgets('a search that failed is not "nothing found"', (tester) async {
    final chats = PagedFeed([0], failure: const Trouble(TroubleKind.timeout));
    await tester.showFound(chats);
    expect(find.textContaining('Nothing found'), findsNothing);
    expect(find.text('That took too long.'), findsOne);
    chats.failure = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Nothing found for “xyzzy”'), findsOne);
  });

  testWidgets('other hits do not hide that a search failed', (tester) async {
    final chats = PagedFeed([0], failure: const Trouble(TroubleKind.timeout));
    await tester.showFound(chats, query: 'dark mode');
    expect(find.text('Appearance', findRichText: true), findsOne);
    expect(find.text('Some chats couldn’t be searched.'), findsOne);
  });

  testWidgets('says when only the latest chats were searched', (tester) async {
    final chats = PagedFeed([0], isEndless: true);
    await tester.showFound(chats);
    expect(chats.asked, mostEmptyPages);
    expect(find.text('Nothing found for “xyzzy”'), findsOne);
    expect(
      find.textContaining('Only the latest chats were searched.'),
      findsOne,
    );
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
