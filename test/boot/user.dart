import 'dart:io';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/words/words.dart';

import 'support.dart';

final Words englishWords = lookupWords(const Locale('en'));

const Size _window = Size(412, 915);

/// Tests with a window, the real time and the real network. Call it first in
/// `main`.
void useRealTime() {
  LiveTestWidgetsFlutterBinding().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  HttpOverrides.global = null;
}

/// Also finds text that is drawn with styles in it.
Finder findText(String text) => find.textContaining(text, findRichText: true);

/// The hand and the eye of the user.
extension User on WidgetTester {
  /// Waits until [finder] is on the screen.
  Future<void> see(Finder finder) async {
    final watch = Stopwatch()..start();
    while (finder.evaluate().isEmpty) {
      if (watch.elapsed > const Duration(seconds: 30)) {
        final seen = [
          for (final text in widgetList<RichText>(find.byType(RichText)))
            text.text.toPlainText(),
        ];
        fail('Never seen: $finder. On the screen: $seen');
      }
      await pump(const Duration(milliseconds: 50));
    }
  }

  /// Lets everything that moves arrive, but never waits for a caret or an orb.
  Future<void> rest() async {
    for (var i = 0; i < 12; i++) {
      await pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> touch(Finder finder) async {
    await see(finder);
    // What can be touched stays where it is: scrolled to the very top of a
    // page it would lie under the bar.
    if (finder.first.hitTestable().evaluate().isEmpty) {
      await ensureVisible(finder.first);
      await rest();
    }
    await tap(finder.first);
    await rest();
  }

  /// Writes into a field, counted from the top.
  Future<void> write(String text, {int at = 0, Finder? fields}) async {
    final all = fields ?? find.byType(EditableText);
    await see(all);
    final field = all.at(at);
    await ensureVisible(field);
    await enterText(field, text);
    await rest();
  }

  /// Writes into the chat and sends it.
  Future<void> say(String text) async {
    final field = find.descendant(
      of: find.byType(FcComposer),
      matching: find.byType(EditableText),
    );
    await write(text, fields: field);
    await touch(
      find.descendant(
        of: find.byType(FcComposer),
        matching: find.bySemanticsLabel(englishWords.chatSend),
      ),
    );
  }

  /// Looks at the app on [phone].
  Future<void> show(AppPhone phone) async {
    view
      ..devicePixelRatio = 2
      ..physicalSize = _window * 2;
    addTearDown(view.reset);
    // What matters here is what happens, not how it moves.
    platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(platformDispatcher.clearAccessibilityFeaturesTestValue);
    await binding.setSurfaceSize(_window);
    addTearDown(() => binding.setSurfaceSize(null));
    await pumpWidget(phone.window!);
    await rest();
  }

  /// Puts the phone away.
  Future<void> leave() => pumpWidget(const SizedBox());
}
