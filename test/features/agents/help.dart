import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/app_harness.dart';

/// The app with these pages open, one on top of the other.
Place at(List<Spot> spots) =>
    Place(destination: Destination.agents, trails: {Destination.agents: spots});

/// The button in a bar with this symbol, whose name only Android shows.
Finder iconed(FcIcon icon) => find.byWidgetPredicate(
  (widget) => widget is FcIconView && widget.icon == icon,
);

/// Text that is made of pieces, as in Markdown.
Finder reading(String text) => find.textContaining(text, findRichText: true);

/// Shows [at] in every look of [looks] and takes a picture of it.
void pictures(
  String name,
  Place at, {
  List<FcLook> looks = AppLooks.all,
  void Function(TestApp app)? prepare,
  Future<void> Function(WidgetTester tester, TestApp app)? act,
}) {
  for (final look in looks) {
    testWidgets('$name, ${look.name}', (tester) async {
      final app = TestApp(isAndroid: !look.language.isApple)..fillWithSamples();
      prepare?.call(app);
      await app.pump(tester, at: at, look: look, picture: true);
      await act?.call(tester, app);
      expect(tester.takeException(), isNull);
      // Two of the looks have the same name.
      final size = look == AppLooks.smallest ? ' smallest' : '';
      await tester.shoot('agents/$name ${look.name}$size');
    });
  }
}

/// For what differs little between the looks.
const List<FcLook> someLooks = [
  AppLooks.glass,
  AppLooks.materialDark,
  AppLooks.materialLargeText,
];

extension Whereabouts on TestApp {
  /// The page on top.
  Spot? get opened =>
      navigator.place.trailOf(navigator.place.destination).lastOrNull;

  /// What the pages have asked the phone for, without looking at folders.
  List<String> get asked => [
    for (final call in thisPhone.calls)
      if (!call.startsWith('files ')) call,
  ];

  /// Goes back like the button of the system.
  Future<void> leave(WidgetTester tester) async {
    await navigator.popRoute();
    await tester.pumpAndSettle();
  }
}

extension Hands on WidgetTester {
  /// Presses the button [id] of the bar, which the system draws with
  /// [DesignLanguage.glass] and the app itself otherwise.
  ///
  /// [first] is the first entry of its menu, which is chosen then.
  Future<void> pressBar(
    String id,
    FcIcon icon, {
    String? word,
    String? first,
  }) async {
    if (element(find.byType(FcPage).first).fc.language ==
        DesignLanguage.glass) {
      const codec = StandardMethodCodec();
      // Only the page on the screen listens to its number.
      for (var page = 1; page < 20; page++) {
        await binding.defaultBinaryMessenger.handlePlatformMessage(
          'ai.flutterclaw/design/chrome',
          codec.encodeMethodCall(
            MethodCall('item', {
              'page': page,
              'id': id,
              'path': [if (first != null) 0],
            }),
          ),
          (_) {},
        );
      }
    } else {
      final text = word == null ? null : find.text(word);
      await tap(text == null || text.evaluate().isEmpty ? iconed(icon) : text);
      if (first != null) {
        await pumpAndSettle();
        await tap(find.text(first));
      }
    }
    await pumpAndSettle();
  }

  /// Scrolls to [what] and taps it.
  Future<void> reach(Object what) async {
    final all = switch (what) {
      final Finder finder => finder,
      _ => find.text('$what'),
    };
    if (all.evaluate().isEmpty) {
      await scrollUntilVisible(
        all,
        200,
        scrollable: find.byType(Scrollable).last,
      );
    }
    final finder = all.first;
    // In the middle, where no bar is above it.
    if (Scrollable.maybeOf(element(finder)) != null) {
      await Scrollable.ensureVisible(element(finder), alignment: 0.5);
      await pumpAndSettle();
    }
    await tap(finder);
    await pumpAndSettle();
  }
}
