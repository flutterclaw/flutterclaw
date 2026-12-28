import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final language in DesignLanguage.values) {
    // Wider than the text, which wraps more often than the window would allow.
    testWidgets('a long text scrolls where it does not fit, ${language.name}', (
      tester,
    ) async {
      await tester.pumpFcApp(
        look: FcLook(language, size: const Size(860, 440), textScale: 2),
        home: FcPage(
          title: 'Page',
          slivers: [
            SliverFillRemaining(
              hasScrollBody: false,
              child: FcEmpty(
                icon: FcIcon.terminal,
                title: 'Something with a rather long title is not here',
                text: 'One sentence that says why this is so. ' * 6,
                action: 'Do something about it',
                onAction: () {},
              ),
            ),
          ],
        ),
      );
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        find.text('Do something about it'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      // It is there from the start, so this has only asked for the scrolling.
      await tester.pump();
      expect(find.text('Do something about it').hitTestable(), findsOneWidget);
    });

    testWidgets('its button is not there twice, ${language.name}', (
      tester,
    ) async {
      var asked = 0;
      await tester.pumpFcApp(
        look: FcLook(language, textScale: 2),
        home: FcPage(
          title: 'Memory',
          primaryAction: FcBarItem(
            id: 'tell',
            icon: FcIcon.add,
            label: 'Tell it something',
            onPressed: () => asked++,
          ),
          slivers: [
            SliverFillRemaining(
              hasScrollBody: false,
              child: FcEmpty(
                title: 'It knows nothing about you',
                action: 'Tell it something',
                onAction: () => asked++,
              ),
            ),
          ],
        ),
      );
      await tester.tap(find.text('Tell it something'));
      expect(asked, 1);
    });

    testWidgets('alone on a page it scrolls between the bars, '
        '${language.name}', (tester) async {
      const text = 'One sentence that says why this is so.';
      await tester.pumpFcApp(
        look: FcLook(language, size: const Size(375, 667), textScale: 3.1),
        home: FcPage(
          title: 'Page',
          bottom: const SizedBox(key: ValueKey('bottom'), height: 90),
          child: FcEmpty(
            title: 'Something is not here',
            text: text,
            action: 'Do something',
            onAction: () {},
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      double top(Finder what) => tester.getTopLeft(what).dy;
      final bar = tester.getBottomLeft(find.text('Page').first).dy;
      expect(top(find.text('Something is not here')), greaterThan(bar));
      await tester.scrollUntilVisible(find.text('Do something'), 200);
      await tester.pump();
      expect(find.text('Do something').hitTestable(), findsOneWidget);
      expect(
        tester.getBottomLeft(find.text('Do something')).dy,
        lessThan(top(find.byKey(const ValueKey('bottom')))),
      );
    });
  }
}
