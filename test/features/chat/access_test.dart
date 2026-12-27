import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

/// A chat that fits on the screen: what is cut by its edge is smaller than a
/// finger. Without a message of the user, whose actions have a flat place that
/// only screen readers find.
Place _short(TestApp app) {
  final chat = app.chatNamed('Trip to Lisbon')
    ..show(
      const Timeline(
        state: TimelineState.current,
        items: [
          Work(
            id: '2',
            entries: [ToolStep(id: 's', tool: 'web_search')],
          ),
          TodoList(
            id: '4',
            entries: [TodoEntry(text: 'Buy tickets')],
          ),
          AgentReply(
            id: '3',
            text:
                'From ten to six on every day but Monday. On the first Sunday '
                'of the month nobody pays, so come early, or it is full.',
          ),
        ],
      ),
    );
  return chatAt(chat.ref);
}

void main() {
  for (final (look, guideline) in [
    (AppLooks.glass, iOSTapTargetGuideline),
    (AppLooks.material, androidTapTargetGuideline),
  ]) {
    for (final (name, at) in [
      ('a chat', _short),
      ('a new chat', (TestApp app) => chatAt(newChat())),
      (
        'details',
        (TestApp app) =>
            chatAt(app.chatNamed('Trip to Lisbon').ref, withDetails: true),
      ),
    ]) {
      testWidgets('$name can be used by everyone, ${look.name}', (
        tester,
      ) async {
        final app = TestApp()..fillWithSamples();
        await app.pump(tester, at: at(app), look: look);
        await expectLater(tester, meetsGuideline(guideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        expect(tester.binding.hasScheduledFrame, isFalse);
      });
    }
  }

  testWidgets('reads from right to left', (tester) async {
    final app = TestApp()..fillWithSamples();
    final chat = app.chatNamed('Trip to Lisbon')
      ..add(const UserMessage(id: 'ar', text: 'متى يفتح المتحف؟'));
    await app.pump(tester, at: chatAt(chat.ref), locale: const Locale('ar'));
    expect(tester.takeException(), isNull);
    final bubble = tester.getCenter(find.text('متى يفتح المتحف؟'));
    expect(bubble.dx, lessThan(tester.view.physicalSize.width / 2));
  });
}
