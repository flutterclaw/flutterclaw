import 'package:fc_design/fc_design.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  for (final look in [AppLooks.glass, AppLooks.glassLargeText]) {
    testWidgets('a mark stands in the middle of its line, ${look.name}', (
      tester,
    ) async {
      final app = TestApp()..fillWithSamples();
      final chat = app.chatNamed('Trip to Lisbon')
        ..show(
          const Timeline(
            state: TimelineState.current,
            items: [
              TodoList(
                id: 'plan',
                entries: [
                  TodoEntry(text: 'Buy tickets', state: TodoState.done),
                  TodoEntry(text: 'Pack'),
                ],
              ),
            ],
          ),
        );
      await app.pump(tester, at: chatAt(chat.ref), look: look);
      final mark = find.byWidgetPredicate(
        (widget) => widget is FcIconView && widget.icon == FcIcon.done,
      );
      expect(
        tester.getCenter(mark).dy,
        moreOrLessEquals(
          tester.getCenter(find.text('Buy tickets')).dy,
          epsilon: 1,
        ),
      );
    });
  }
}
