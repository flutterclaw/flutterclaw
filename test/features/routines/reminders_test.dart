import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/app_harness.dart';
import 'helpers.dart';

void main() {
  List<PlannedNotice> samples() => [
    PlannedNotice(
      id: 'a',
      title: 'Call Ana',
      body: 'About the keys',
      next: DateTime(2026, 3, 19, 9),
      askedBy: 'Molty',
      about: (agentId: 'default', sessionId: 'c1'),
    ),
    PlannedNotice(
      id: 'b',
      title: 'Put the bins out',
      body: '',
      next: DateTime(2026, 3, 23, 20),
      askedBy: 'Molty',
      time: const ClockTime(20, 0),
      weekdays: const {1, 2, 3, 4, 5},
    ),
    PlannedNotice(
      id: '1001',
      title: 'Passport',
      body: '',
      next: DateTime(2026, 6, 1, 10),
    ),
  ];

  testWidgets('are listed next to the routines, with when and from whom', (
    tester,
  ) async {
    final app = TestApp()..fillWithSamples();
    app.phone.plannedNotices.kept.addAll(samples());
    await app.pump(tester, at: listPlace);
    await tester.scrollUntilVisible(find.text('Passport'), 200);
    expect(find.text('Reminders'), findsOneWidget);
    expect(find.text('Tomorrow, 9:00\u202fAM · Molty'), findsOneWidget);
    expect(find.text('Weekdays at 8:00\u202fPM · Molty'), findsOneWidget);
    await tester.shoot('routines/reminders');
  });

  testWidgets('one is deleted after a question, and the list knows', (
    tester,
  ) async {
    final app = TestApp();
    app.phone.plannedNotices.kept.add(samples().first);
    await app.pump(tester, at: listPlace);
    // There is something here, and the examples still help.
    expect(find.text('Let an agent do it for you'), findsNothing);
    await tester.shoot('routines/reminders alone');

    await tester.longPress(find.text('Call Ana'));
    await tester.pumpAndSettle();
    await tapOn(tester, buttonNamed('Delete'));
    expect(find.text('Delete “Call Ana”?'), findsOneWidget);
    expect(app.phone.plannedNotices.kept, hasLength(1));
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    expect(app.phone.plannedNotices.kept, isEmpty);
    expect(find.text('Reminders'), findsNothing);
  });

  testWidgets('a tap opens the chat it came from', (tester) async {
    final app = TestApp();
    app.phone.plannedNotices.kept.add(samples().first);
    await app.pump(tester, at: listPlace);
    await tester.tap(find.widgetWithText(FcRow, 'Call Ana'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final top = app.navigator.place.trails[Destination.routines]!.last;
    expect((top as ChatSpot).chat.chatId, 'c1');
  });

  testWidgets('says that they may be late, and where to change that', (
    tester,
  ) async {
    final app = TestApp();
    app.phone.plannedNotices
      ..kept.add(samples().first)
      ..isExact = false;
    await app.pump(tester, at: listPlace);
    await tapOn(tester, rowNamed('They may come late'));
    expect(app.phone.plannedNotices.openedSettings, 1);
  });
}
