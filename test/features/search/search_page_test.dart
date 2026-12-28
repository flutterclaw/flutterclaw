import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/search/hit_row.dart';
import 'package:flutterclaw/features/search/result_news.dart';

import '../../support/app_harness.dart';

void main() {
  late TestApp app;

  Future<void> open(
    WidgetTester tester, {
    bool isAndroid = true,
    FcLook? look,
  }) async {
    app = TestApp(isAndroid: isAndroid)..fillWithSamples();
    await app.pump(
      tester,
      at: isAndroid
          ? const Place(covers: [SearchCover()])
          : const Place(destination: Destination.search),
      look: look ?? (isAndroid ? AppLooks.material : AppLooks.glass),
      settle: false,
    );
    await tester.rest();
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(EditableText), text);
    await tester.rest();
  }

  testWidgets('finds chats of all machines while typing', (tester) async {
    await open(tester);
    await type(tester, 'lisbon');
    expect(find.text('Trip to Lisbon', findRichText: true), findsOne);
    expect(find.text('Prices to Lisbon', findRichText: true), findsOne);
    await type(tester, 'nightly build');
    expect(find.text('Fix the nightly build', findRichText: true), findsOne);
    expect(find.text('Trip to Lisbon', findRichText: true), findsNothing);
  });

  testWidgets('on Android a chat opens in place of the search', (tester) async {
    await open(tester);
    await type(tester, 'trip to');
    await tester.tap(find.text('Trip to Lisbon', findRichText: true));
    await tester.rest();
    expect(app.navigator.place.covers, isEmpty);
    expect(app.navigator.place.trailOf(Destination.chats), [
      ChatSpot(app.chatNamed('Trip to Lisbon').ref),
    ]);
  });

  testWidgets('on iOS the way back leads to the other hits', (tester) async {
    await open(tester, isAndroid: false);
    await type(tester, 'trip to');
    await tester.tap(find.text('Trip to Lisbon', findRichText: true));
    await tester.rest();
    expect(app.navigator.place.trailOf(Destination.search), [
      ChatSpot(app.chatNamed('Trip to Lisbon').ref),
    ]);
  });

  testWidgets('on iOS the agents are there before anything is typed', (
    tester,
  ) async {
    await open(tester, isAndroid: false);
    await tester.tap(find.bySemanticsLabel('Rune'));
    await tester.rest();
    expect(
      app.navigator.place.trailOf(Destination.search).single,
      isA<AgentSpot>(),
    );
  });

  testWidgets('a page of the settings opens with its way back', (tester) async {
    await open(tester);
    await type(tester, 'dark mode');
    await tester.tap(find.text('Appearance', findRichText: true));
    await tester.rest();
    expect(
      app.navigator.place.covers.last,
      const SettingsCover([AppearanceSpot()]),
    );
  });

  testWidgets('finds Linux only where there is Linux', (tester) async {
    for (final isAndroid in [true, false]) {
      await open(tester, isAndroid: isAndroid);
      await type(tester, 'linux');
      expect(
        find.byWidgetPredicate(
          (widget) => widget is HitRow && widget.title == 'Linux',
        ),
        isAndroid ? findsOne : findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('an agent leads to its page', (tester) async {
    await open(tester);
    await type(tester, 'rune');
    await tester.tap(find.text('Rune', findRichText: true).first);
    await tester.rest();
    expect(
      app.navigator.place.trailOf(Destination.agents).single,
      isA<AgentSpot>(),
    );
  });

  testWidgets('a routine leads to its page', (tester) async {
    await open(tester);
    await type(tester, 'briefing');
    await tester.tap(find.text('Morning briefing', findRichText: true).first);
    await tester.rest();
    expect(
      app.navigator.place.trailOf(Destination.routines).single,
      isA<RoutineSpot>(),
    );
  });

  testWidgets('says when there is nothing, and what was not searched', (
    tester,
  ) async {
    await open(tester);
    app.studio.link.value = const LinkBlocked(Trouble(TroubleKind.signedOut));
    await type(tester, 'xyzzy');
    expect(find.text('Nothing found for “xyzzy”'), findsOne);
    expect(find.textContaining('searched right now: Studio Mac'), findsOne);
  });

  testWidgets('a machine that is out of reach is no reason to give up', (
    tester,
  ) async {
    await open(tester);
    app.studio.link.value = const LinkConnecting();
    await type(tester, 'xyzzy');
    expect(find.textContaining('searched right now'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
    await tester.rest();
    expect(find.textContaining('searched right now: Studio Mac'), findsOne);
  });

  testWidgets('recent searches come back with a tap and can be forgotten', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('Find anything'), findsOne);
    await type(tester, 'lisbon');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await type(tester, 'garden');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await type(tester, '');
    expect(find.text('Recent'), findsOne);
    await tester.tap(find.byTooltip('Forget “garden”'));
    await tester.rest();
    expect(find.text('garden'), findsNothing);
    await tester.tap(find.text('lisbon'));
    await tester.rest();
    expect(find.text('Trip to Lisbon', findRichText: true), findsOne);
    await type(tester, '');
    await tester.tap(find.text('Clear'));
    await tester.rest();
    expect(find.text('Find anything'), findsOne);
  });

  for (final look in [AppLooks.material, AppLooks.tablet, AppLooks.glass]) {
    testWidgets('the field is as wide as the hits, ${look.name}', (
      tester,
    ) async {
      await open(tester, isAndroid: look != AppLooks.glass, look: look);
      await type(tester, 'lisbon');
      final field = tester.getRect(find.byType(FcSearchField));
      final hits = tester.getRect(find.byType(HitRow).first);
      expect((field.left, field.right), (hits.left, hits.right));
    });
  }

  testWidgets('typing goes on while the page closes', (tester) async {
    await open(tester);
    await tester.enterText(find.byType(EditableText), 'lis');
    app.navigator.uncover();
    await tester.rest();
    expect(tester.takeException(), isNull);
  });

  for (final isAndroid in [true, false]) {
    testWidgets('can be used by everybody, Android: $isAndroid', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await open(tester, isAndroid: isAndroid);
      await type(tester, 'lisbon');
      await expectLater(
        tester,
        meetsGuideline(
          isAndroid ? androidTapTargetGuideline : iOSTapTargetGuideline,
        ),
      );
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      expect(find.bySemanticsLabel(RegExp('Trip to Lisbon')), findsWidgets);
      semantics.dispose();
    });
  }

  testWidgets('what was found has the whole line in the largest letters', (
    tester,
  ) async {
    await open(tester, isAndroid: false, look: AppLooks.glassLargestText);
    await type(tester, 'notif');
    expect(find.text('Notifications', findRichText: true), findsOne);
    expect(tester.takeException(), isNull);
    expect(tester.findObstacles(target: 0), isEmpty);
  });

  testWidgets('a screen reader hears what was found', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester);
    await type(tester, 'nightly build');
    expect(
      tester.getSemantics(find.byType(ResultNews)),
      isSemantics(label: '1 result', isLiveRegion: true),
    );
    await type(tester, 'xyzzy');
    expect(
      tester.getSemantics(find.byType(ResultNews)),
      isSemantics(label: 'Nothing found for “xyzzy”', isLiveRegion: true),
    );

    await open(tester, isAndroid: false);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(supportsAnnounce: true);
    await type(tester, 'nightly build');
    expect(
      [for (final said in tester.takeAnnouncements()) said.message],
      ['1 result'],
    );
    semantics.dispose();
  });
}

extension on WidgetTester {
  /// Orbs breathe while an agent works, so the screen never settles.
  Future<void> rest() async {
    for (var i = 0; i < 12; i++) {
      await pump(const Duration(milliseconds: 100));
    }
  }
}
