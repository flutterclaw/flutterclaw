import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/chats/older_chats.dart';

import 'paged_feed.dart';

void main() {
  test('one page is enough when it brings something', () async {
    final feed = PagedFeed([2, 3, 4]);
    expect(await loadMoreChats(feed), MoreChats.came);
    expect(feed.state.value.chats, hasLength(5));
    expect(feed.asked, 1);
  });

  test('goes on when a page has nothing for this list', () async {
    // Fifty runs of a routine in a row are no chats of the user.
    final feed = PagedFeed([2, 0, 0, 0, 1, 5]);
    expect(await loadMoreChats(feed), MoreChats.came);
    expect(feed.state.value.chats, hasLength(3));
    expect(feed.asked, 4);
  });

  test('the end is the end', () async {
    final feed = PagedFeed([2, 0, 0]);
    expect(await loadMoreChats(feed), MoreChats.came);
    expect(feed.state.value.hasMore, isFalse);
  });

  test(
    'a machine that promises more than it has is not asked for ever',
    () async {
      final feed = PagedFeed([2], isEndless: true);
      expect(await loadMoreChats(feed), MoreChats.notYet);
      expect(feed.asked, mostEmptyPages);
    },
  );

  test('waits for a list that is loading already', () async {
    final feed = PagedFeed([2, 1]);
    // Pulled down at the moment the end came into view.
    final refreshing = feed.refresh();
    expect(await loadMoreChats(feed), MoreChats.came);
    expect(feed.state.value.chats, hasLength(3));
    await refreshing;
  });

  test('a failure ends it', () async {
    final feed = PagedFeed([2, 1])
      ..failure = const Trouble(TroubleKind.timeout);
    expect(await loadMoreChats(feed), MoreChats.failed);
    expect(feed.asked, 1);
    feed
      ..failure = TimeoutException('not told in the state')
      ..throws = true;
    expect(await loadMoreChats(feed), MoreChats.failed);
    expect(feed.asked, 2);
  });

  test('stops when nobody wants to know any more', () async {
    final feed = PagedFeed([2], isEndless: true);
    var isWanted = true;
    final outcome = loadMoreChats(feed, isWanted: () => isWanted);
    await Future<void>.delayed(const Duration(milliseconds: 1));
    isWanted = false;
    await outcome;
    expect(feed.asked, lessThan(mostEmptyPages));
  });

  test('a list that is closed meanwhile lets go', () async {
    final feed = PagedFeed([2], isEndless: true);
    final outcome = loadMoreChats(feed);
    feed.close();
    await expectLater(outcome, completes);
  });
}
