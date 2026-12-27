import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  Widget page(Widget child) => SingleChildScrollView(child: child);

  testWidgets('the question is read before the buttons that answer it', (
    tester,
  ) async {
    await tester.pumpChat(
      page(
        FcUserBubble(
          text: 'Plan the trip',
          state: FcSendState.failed,
          problem: 'This costs 4 dollars. Send it?',
          onRetry: () {},
          retryLabel: 'Send anyway',
          onDiscard: () {},
        ),
      ),
    );
    final read = tester.semantics
        .simulatedAccessibilityTraversal()
        .map((node) => node.label)
        .toList();
    expect(
      read.indexWhere((label) => label.contains('4 dollars')),
      lessThan(read.indexWhere((label) => label.contains('Send anyway'))),
    );
    expect(
      tester.getBottomLeft(find.textContaining('4 dollars')).dy,
      lessThanOrEqualTo(tester.getTopLeft(find.text('Send anyway')).dy),
    );
  });

  testWidgets('screen readers have a button for the actions of a message', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    Future<void> show({required bool byReader}) => tester.pumpChat(
      Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(accessibleNavigation: byReader),
          child: page(const FcUserBubble(text: 'Plan the trip', time: '9:41')),
        ),
      ),
    );
    await show(byReader: false);
    expect(find.bySemanticsLabel('Message actions'), findsNothing);
    await show(byReader: true);
    final button = find.bySemanticsLabel('Message actions');
    final size = tester.getSemantics(button).rect.size;
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, greaterThanOrEqualTo(48));
    // A finger at the edge of it counts as well.
    await tester.tapAt(
      tester.getTopRight(find.byType(FcIconButton)) + const Offset(-4, 24),
    );
    await tester.pumpAndSettle();
    expect(find.text('Select text'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('the keyboard reaches a message and what can be done with it', (
    tester,
  ) async {
    await tester.pumpChat(
      page(const FcUserBubble(text: 'Plan the trip', time: '9:41')),
    );
    // The app has the Tab key, this stage does not.
    primaryFocus!.nextFocus();
    await tester.pumpAndSettle();
    expect(find.text('9:41'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('9:41'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('9:41'), findsNothing);
  });

  testWidgets('a message of files has its time and its menu', (tester) async {
    await tester.pumpChat(
      page(
        FcUserBubble(
          text: '',
          time: '9:41',
          attachments: [
            const PaintedImage(AgentHue.wing).attachment('beach.jpg'),
          ],
          actions: [FcAction(label: 'New chat from here', onSelected: () {})],
        ),
      ),
    );
    await tester.longPress(find.byType(FcAttachmentGrid));
    await tester.pumpAndSettle();
    expect(find.text('New chat from here'), findsOneWidget);
    expect(find.text('Copy'), findsNothing);
  });
}
