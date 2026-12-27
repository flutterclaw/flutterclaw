import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/app_harness.dart';
import '../chats/paged_feed.dart';
import 'found_help.dart';

void main() {
  Future<void> show(
    WidgetTester tester,
    FcLook look,
    String name, {
    String type = '',
    List<String> recent = const [],
  }) async {
    final isApple = look.language.isApple;
    final app = TestApp(isAndroid: !isApple)..fillWithSamples();
    if (recent.isNotEmpty) {
      app.preferences.text('search_recent').value =
          '[${recent.map((query) => '"$query"').join(',')}]';
    }
    await app.pump(
      tester,
      at: isApple
          ? const Place(destination: Destination.search)
          : const Place(covers: [SearchCover()]),
      look: look,
      picture: true,
      settle: false,
    );
    await tester.rest();
    if (type.isNotEmpty) {
      await tester.enterText(find.byType(EditableText), type);
      await tester.rest();
    }
    expect(tester.takeException(), isNull);
    await tester.shoot(
      'search/$name ${look == AppLooks.smallest ? 'smallest' : look.name}',
    );
  }

  for (final look in AppLooks.all) {
    testWidgets('hits, ${look.name}', (tester) async {
      await show(tester, look, 'hits', type: 'lis');
    });
  }

  for (final look in [
    AppLooks.glass,
    AppLooks.materialDark,
    AppLooks.materialLargeText,
  ]) {
    testWidgets('before, ${look.name}', (tester) async {
      await show(tester, look, 'before');
    });
    testWidgets('recent, ${look.name}', (tester) async {
      await show(
        tester,
        look,
        'recent',
        recent: ['lisbon', 'nightly build', 'what the lease says'],
      );
    });
    testWidgets('settings, ${look.name}', (tester) async {
      await show(tester, look, 'settings', type: 'no');
    });
    testWidgets('nothing, ${look.name}', (tester) async {
      await show(tester, look, 'nothing', type: 'xyzzy');
    });
    testWidgets('not everything, ${look.name}', (tester) async {
      const trouble = Trouble(TroubleKind.timeout);
      for (final (name, query, chats) in [
        ('end failed', 'chat', PagedFeed([3, 3])..failure = trouble),
        ('end later', 'chat', PagedFeed([3], isEndless: true)),
        ('incomplete', 'dark mode', PagedFeed([0], failure: trouble)),
        ('failed', 'xyzzy', PagedFeed([0], failure: trouble)),
        ('latest only', 'xyzzy', PagedFeed([0], isEndless: true)),
      ]) {
        await tester.showFound(chats, query: query, look: look, picture: true);
        await tester.shoot('search/$name ${look.name}');
        await tester.pumpWidget(const SizedBox());
      }
    });
  }
}

extension on WidgetTester {
  /// Orbs breathe while an agent works, so the screen never settles.
  Future<void> rest() async {
    for (var i = 0; i < 12; i++) {
      await pump(const Duration(milliseconds: 100));
    }
  }
}
