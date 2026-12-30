import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  late FocusNode focus;

  /// A real page: its frame takes the keyboard out of what the content sees.
  Future<void> pump(
    WidgetTester tester, {
    required DesignLanguage language,
    required int count,
    bool keyboard = true,
  }) async {
    focus = FocusNode();
    if (keyboard) {
      tester.view.viewInsets = FakeViewPadding(
        bottom: 300 * tester.view.devicePixelRatio,
      );
      addTearDown(tester.view.resetViewInsets);
    }
    await tester.pumpChat(
      FcPage(
        title: 'Chat',
        bottom: Focus(
          focusNode: focus,
          child: const SizedBox(height: 50, width: 200),
        ),
        child: FcTranscript(
          ids: [for (var i = 0; i < count; i++) 'm$i'],
          itemBuilder: (context, id) => SizedBox(height: 60, child: Text(id)),
          empty: const Center(child: Text('nothing yet')),
        ),
      ),
      look: FcLook(language, reduceMotion: true),
    );
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasFocus, isTrue);
  }

  for (final language in DesignLanguage.values) {
    group('${language.name}: the keyboard goes', () {
      for (final (name, count) in [('long', 40), ('short', 2), ('empty', 0)]) {
        testWidgets('when a $name chat is pulled down', (tester) async {
          await pump(tester, language: language, count: count);
          await tester.dragFrom(const Offset(100, 200), const Offset(0, 120));
          await tester.pumpAndSettle();
          expect(focus.hasFocus, isFalse);
        });

        testWidgets('when a $name chat is touched', (tester) async {
          await pump(tester, language: language, count: count);
          await tester.tapAt(const Offset(300, 250));
          await tester.pumpAndSettle();
          expect(focus.hasFocus, isFalse);
        });
      }
    });

    testWidgets('${language.name}: without a keyboard on the screen the focus '
        'stays', (tester) async {
      await pump(tester, language: language, count: 40, keyboard: false);
      await tester.dragFrom(const Offset(100, 200), const Offset(0, 120));
      await tester.tapAt(const Offset(300, 250));
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isTrue);
    });
  }
}
