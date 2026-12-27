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
  Future<void> pressBar(String id, FcIcon icon, {String? word}) async {
    if (element(find.byType(FcPage).first).fc.language ==
        DesignLanguage.glass) {
      const codec = StandardMethodCodec();
      // Only the page on the screen listens to its number.
      for (var page = 1; page < 20; page++) {
        await binding.defaultBinaryMessenger.handlePlatformMessage(
          'ai.flutterclaw/design/chrome',
          codec.encodeMethodCall(
            MethodCall('item', {'page': page, 'id': id, 'path': <int>[]}),
          ),
          (_) {},
        );
      }
    } else {
      final text = word == null ? null : find.text(word);
      await tap(text == null || text.evaluate().isEmpty ? iconed(icon) : text);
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
