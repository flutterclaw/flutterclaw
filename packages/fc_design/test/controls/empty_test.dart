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
        look: FcLook(language, size: const Size(480, 700), textScale: 2),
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
  }
}
