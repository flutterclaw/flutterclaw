import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  late TestApp app;
  late FakeChat chat;
  setUp(() {
    app = TestApp()..fillWithSamples();
    chat = app.chatNamed('Trip to Lisbon');
  });

  Future<void> open(WidgetTester tester) =>
      app.pump(tester, at: chatAt(chat.ref, withDetails: true));

  Future<void> reach(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
  }

  testWidgets('says how full the chat is and summarizes it', (tester) async {
    await open(tester);
    expect(find.textContaining('48.2K of 200K'), findsOneWidget);
    await tester.tap(find.text('Summarize now'));
    await tester.pumpAndSettle();
    expect(chat.calls, contains('compact'));
  });

  testWidgets('lists the files of the chat and shares one', (tester) async {
    await open(tester);
    await reach(tester, find.text('Lisbon budget.xlsx'));
    await tester.tap(find.text('Lisbon budget.xlsx'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share').last);
    await tester.pumpAndSettle();
    expect(app.outside.calls.join(' '), contains('share'));
  });

  testWidgets('deletes the chat after saying what is lost', (tester) async {
    await open(tester);
    await reach(tester, find.text('Delete'));
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    expect(app.machine.allChats.contains(chat), isFalse);
    expect(app.navigator.place.trailOf(Destination.chats), isEmpty);
  });

  testWidgets('only offers what the machine can do', (tester) async {
    app.machine.info.value = const MachineInfo(name: 'Phone', version: '2');
    await open(tester);
    expect(find.text('Summarize now'), findsNothing);
    expect(find.text('Delete'), findsNothing);
    expect(find.text('Archive'), findsNothing);
  });

  testWidgets('stands next to the chat in a large window', (tester) async {
    await app.pump(tester, at: chatAt(chat.ref), look: AppLooks.tablet);
    expect(find.text('Room in this chat'), findsNothing);
    await tester.tap(find.byTooltip('More about this chat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chat details'));
    await tester.pumpAndSettle();
    expect(find.text('Room in this chat'), findsOneWidget);
    expect(app.preferences.showDetails.value, isTrue);
  });
}
