import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show Consumer;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/chats/chat_deeds.dart';
import 'package:flutterclaw/features/chats/chat_feed_view.dart';

import '../../support/app_harness.dart';
import 'paged_feed.dart';

void main() {
  for (final look in AppLooks.all) {
    testWidgets('chats, ${look.name}', (tester) async {
      final app = TestApp(isAndroid: !look.language.isApple)..fillWithSamples();
      await app.pump(tester, look: look, picture: true, settle: false);
      await tester.settleWorking();
      expect(tester.takeException(), isNull);
      await tester.shoot(
        'chats/list ${look == AppLooks.smallest ? 'smallest' : look.name}',
      );
    });
  }

  for (final look in _some) {
    testWidgets('chat open beside or above, ${look.name}', (tester) async {
      final app = TestApp(isAndroid: !look.language.isApple)..fillWithSamples();
      app.studio.link.value = const LinkBlocked(Trouble(TroubleKind.signedOut));
      await app.pump(tester, look: look, picture: true, settle: false);
      await tester.settleWorking();
      expect(tester.takeException(), isNull);
      await tester.shoot('chats/signed out ${look.name}');
    });

    testWidgets('archive, ${look.name}', (tester) async {
      final app = TestApp(isAndroid: !look.language.isApple)..fillWithSamples();
      await app.pump(
        tester,
        at: const Place(
          trails: {
            Destination.chats: [ArchivedChatsSpot()],
          },
        ),
        look: look,
        picture: true,
        settle: false,
      );
      await tester.settleWorking();
      expect(tester.takeException(), isNull);
      await tester.shoot('chats/archive ${look.name}');
    });

    testWidgets('nothing yet, ${look.name}', (tester) async {
      final app = TestApp(isAndroid: !look.language.isApple);
      await app.pump(tester, look: look, picture: true);
      expect(tester.takeException(), isNull);
      await tester.shoot('chats/empty ${look.name}');
    });
  }

  for (final look in [AppLooks.iPad, AppLooks.tablet]) {
    testWidgets('chat beside the list, ${look.name}', (tester) async {
      final app = TestApp(isAndroid: !look.language.isApple)..fillWithSamples();
      await app.pump(
        tester,
        at: Place(
          trails: {
            Destination.chats: [
              ChatSpot(app.chatNamed('What the lease says about pets').ref),
            ],
          },
        ),
        look: look,
        picture: true,
        settle: false,
      );
      await tester.settleWorking();
      await tester.shoot('chats/beside ${look.name}');
    });
  }

  for (final look in _some) {
    testWidgets('the end of the list, ${look.name}', (tester) async {
      final now = TestApp().now;
      const trouble = Trouble(TroubleKind.timeout);
      for (final (name, feed) in [
        ('end failed', PagedFeed([3, 3], at: now)..failure = trouble),
        ('end later', PagedFeed([3], at: now, isEndless: true)),
        ('none recent', PagedFeed([0], isEndless: true)),
      ]) {
        await TestApp(isAndroid: !look.language.isApple).pump(
          tester,
          look: look,
          picture: true,
          home: Consumer(
            builder: (context, ref, _) => FcPage(
              title: shownWords.appChats,
              slivers: [
                ChatsSliver(
                  feed,
                  machines: const [],
                  deeds: ChatDeeds(context, ref),
                  empty: const SizedBox(),
                ),
              ],
            ),
          ),
        );
        await tester.shoot('chats/$name ${look.name}');
        await tester.pumpWidget(const SizedBox());
      }
    });
  }

  testWidgets('menus and filters', (tester) async {
    final app = TestApp()..fillWithSamples();
    await app.pump(tester, picture: true, settle: false);
    await tester.settleWorking();
    await tester.tap(find.byTooltip(shownWords.chatsFilter));
    await tester.settleWorking();
    await tester.shoot('chats/filter menu');
    // In some languages the page of the agents has the same name.
    await tester.tap(find.text(shownWords.chatsByAgent).last);
    await tester.settleWorking();
    await tester.shoot('chats/filter agents');
    await tester.tap(find.text('Nova').last);
    await tester.settleWorking();
    await tester.shoot('chats/filtered');
    await tester.longPress(find.text('What the lease says about pets'));
    await tester.settleWorking();
    await tester.shoot('chats/row menu');
  });

  for (final look in [AppLooks.glass, AppLooks.material]) {
    testWidgets('swiped, and mirrored, ${look.name}', (tester) async {
      final app = TestApp(isAndroid: !look.language.isApple)..fillWithSamples();
      app.chatNamed('Trip to Lisbon').update(title: 'رحلة إلى لشبونة 🇵🇹');
      final mirrored = FcLook(look.language, direction: TextDirection.rtl);
      await app.pump(tester, look: mirrored, picture: true, settle: false);
      await tester.settleWorking();
      expect(tester.takeException(), isNull);
      await tester.shoot('chats/mirrored ${look.name}');
      for (final (name, by) in [('start', 160.0), ('end', -160.0)]) {
        final world = TestApp(isAndroid: !look.language.isApple)
          ..fillWithSamples();
        await tester.pumpWidget(const SizedBox());
        await world.pump(tester, look: look, picture: true, settle: false);
        await tester.settleWorking();
        await tester.drag(find.text('Compare heat pumps'), Offset(by, 0));
        await tester.settleWorking();
        await tester.shoot('chats/swiped $name ${look.name}');
      }
    });
  }
}

const _some = [
  AppLooks.glass,
  AppLooks.materialDark,
  AppLooks.materialLargeText,
];

extension on WidgetTester {
  /// An agent that works breathes, so the screen never settles.
  Future<void> settleWorking() async {
    for (var i = 0; i < 12; i++) {
      await pump(const Duration(milliseconds: 100));
    }
  }
}
