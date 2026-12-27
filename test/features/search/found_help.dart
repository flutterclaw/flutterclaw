import 'package:fc_design/fc_design.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/search/found_view.dart';
import 'package:flutterclaw/features/search/matching.dart';
import 'package:flutterclaw/features/search/search_desk.dart';

import '../../support/app_harness.dart';
import '../chats/paged_feed.dart';

extension ShowsFound on WidgetTester {
  /// Shows what is found for [query] when [chats] are the answer.
  Future<void> showFound(
    PagedFeed chats, {
    String query = 'xyzzy',
    FcLook look = AppLooks.material,
    bool picture = false,
  }) async {
    final desk = SearchDesk(
      _Feeds([
        chats,
        PagedFeed([0]),
      ]),
    );
    addTearDown(desk.dispose);
    await TestApp(isAndroid: !look.language.isApple).pump(
      this,
      settle: false,
      look: look,
      picture: picture,
      home: FcPage(
        title: 'Search',
        grouped: true,
        slivers: [
          FoundView(
            SearchWords(query),
            query: query,
            desk: desk,
            onOpen: (_, _) {},
            onOpenSettings: (_) {},
          ),
        ],
      ),
    );
    desk
      ..look(query)
      ..lookNow();
    await pumpAndSettle();
  }
}

final class _Feeds implements Fleet {
  _Feeds(this._feeds);

  final List<ChatFeed> _feeds;

  @override
  ChatFeed chats(ChatFilter filter) => _feeds.removeAt(0);

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
