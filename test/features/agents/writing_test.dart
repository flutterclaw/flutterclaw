import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/agents/memory_page.dart';
import 'package:flutterclaw/features/agents/personality_page.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../../support/app_harness.dart';
import 'help.dart';

void main() {
  late TestApp app;
  setUp(() => app = TestApp()..fillWithSamples());

  Future<void> leave(WidgetTester tester) => app.leave(tester);

  group('personality', () {
    const soul = ('default', AgentDocument.soul);
    final page = at(const [PersonalitySpot('phone', 'default')]);
    String? now() => app.thisPhone.agents.documents[soul];

    testWidgets('is saved when the page is left, and undone', (tester) async {
      final before = now();
      await app.pump(tester, at: page);
      await tester.enterText(find.byType(EditableText), 'You are kind.');
      expect(app.asked, isEmpty);
      await leave(tester);
      expect(find.byType(PersonalityPage), findsNothing);
      expect(now(), 'You are kind.');
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(now(), before);
    });

    testWidgets('what was saved when the app was put away can be undone', (
      tester,
    ) async {
      final before = now();
      await app.pump(tester, at: page);
      await tester.enterText(find.byType(EditableText), 'You are kind.');
      const away = [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ];
      away.forEach(tester.binding.handleAppLifecycleStateChanged);
      await tester.pump();
      expect(now(), 'You are kind.');
      away.reversed.forEach(tester.binding.handleAppLifecycleStateChanged);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      await leave(tester);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(now(), before);
    });

    testWidgets('an unchanged text is not written', (tester) async {
      await app.pump(tester, at: page);
      expect(find.byType(PersonalityPage), findsOneWidget);
      await leave(tester);
      expect(find.byType(PersonalityPage), findsNothing);
      expect(app.asked, isEmpty);
      expect(find.text('Undo'), findsNothing);
    });

    testWidgets('a text that was not saved is there again', (tester) async {
      await app.pump(tester, at: page);
      await tester.enterText(find.byType(EditableText), 'You are kind.');
      app.thisPhone.nextTrouble = const Trouble(TroubleKind.timeout);
      await leave(tester);
      expect(now(), isNot('You are kind.'));
      app.navigator.place = page;
      await tester.pumpAndSettle();
      expect(find.text('You are kind.'), findsOneWidget);
      await leave(tester);
      expect(now(), 'You are kind.');
    });

    testWidgets('both write at the same time', (tester) async {
      await app.pump(tester, at: page);
      app.thisPhone.agents.documents[soul] = 'First of the agent';
      app.thisPhone.agents.changes.add('default');
      await tester.pumpAndSettle();
      expect(find.text('First of the agent'), findsOneWidget);

      await tester.enterText(find.byType(EditableText), 'Mine');
      app.thisPhone.agents.documents[soul] = 'Second of the agent';
      app.thisPhone.agents.changes.add('default');
      await tester.pumpAndSettle();
      expect(find.text('Mine'), findsOneWidget);
      await tester.tap(find.text('Keep mine'));
      await tester.pumpAndSettle();
      await leave(tester);
      expect(now(), 'Mine');
    });

    testWidgets('something to start from', (tester) async {
      await app.pump(tester, at: at(const [PersonalitySpot('phone', 'nova')]));
      await tester.reach('Learning');
      expect(find.text('Start from'), findsNothing);
      expect(find.textContaining('You are Nova'), findsOneWidget);
    });

    testWidgets('can be read again after a failure', (tester) async {
      app.thisPhone.agents.unreadable = const Trouble(TroubleKind.notReady);
      await app.pump(tester, at: page);
      app.thisPhone.agents.unreadable = null;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.byType(EditableText), findsOneWidget);
    });
  });

  group('memory', () {
    const user = ('default', AgentDocument.user);
    final page = at(const [
      AgentSpot('phone', 'default'),
      MemorySpot('phone', 'default'),
    ]);
    List<String>? now() => app.thisPhone.agents.remembered[user];

    testWidgets('something new', (tester) async {
      await app.pump(tester, at: page);
      await tester.tap(find.text('Tell it something'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(app.asked, isEmpty, reason: 'nothing was written');
      await tester.enterText(find.byType(EditableText), 'Has two cats.');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(now()!.last, 'Has two cats.');
      expect(find.text('Has two cats.'), findsOneWidget);
    });

    testWidgets('a correction', (tester) async {
      await app.pump(tester, at: page);
      await tester.tap(find.text('Allergic to hazelnuts.'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), 'Allergic to nuts.');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(now()![1], 'Allergic to nuts.');
      expect(find.text('Allergic to hazelnuts.'), findsNothing);
    });

    testWidgets('one is forgotten, and undone after leaving', (tester) async {
      await app.pump(tester, at: page);
      await tester.drag(
        find.text('Allergic to hazelnuts.'),
        const Offset(-300, 0),
      );
      await tester.pumpAndSettle();
      if (find.text('Forget').evaluate().isNotEmpty) {
        await tester.tap(find.text('Forget'));
        await tester.pumpAndSettle();
      }
      expect(now(), hasLength(2));
      await leave(tester);
      expect(find.byType(MemoryPage), findsNothing);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(now()![1], 'Allergic to hazelnuts.');
      expect(tester.takeException(), isNull);
    });

    testWidgets('both are kept when the agent was faster', (tester) async {
      await app.pump(tester, at: page);
      await tester.tap(find.text('Allergic to hazelnuts.'));
      await tester.pumpAndSettle();
      app.thisPhone.agents.remembered[user] = ['Allergic to walnuts.'];
      await tester.enterText(find.byType(EditableText), 'Allergic to nuts.');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(now(), ['Allergic to walnuts.']);
      expect(find.textContaining('Molty has changed this'), findsOneWidget);
      expect(find.text('Allergic to nuts.'), findsOneWidget);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(now(), ['Allergic to walnuts.', 'Allergic to nuts.']);
      expect(find.byType(EditableText), findsNothing);
      expect(find.text('Allergic to walnuts.'), findsOneWidget);
    });

    testWidgets('what the phone refuses is not lost', (tester) async {
      await app.pump(tester, at: page);
      await tester.tap(find.text('Tell it something'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), 'My code is 1234');
      await tester.pumpAndSettle();
      app.thisPhone.nextTrouble = const Trouble(TroubleKind.refusedByMachine);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('My code is 1234'), findsOneWidget);
      const refused = 'This looks like a password';
      expect(find.textContaining(refused), findsOneWidget);
      await tester.enterText(find.byType(EditableText), 'Likes tea.');
      await tester.pumpAndSettle();
      expect(find.textContaining(refused), findsNothing);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(now()!.last, 'Likes tea.');
    });

    testWidgets('says how much too long a text is', (tester) async {
      await app.pump(tester, at: page);
      final room = 1375 - memorySize(now()!) - 3;
      await tester.tap(find.text('Tell it something'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), 'a' * (room + 7));
      await tester.pumpAndSettle();
      expect(find.textContaining('7 characters too many.'), findsOneWidget);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(app.asked, isEmpty);
      await tester.enterText(find.byType(EditableText), 'a' * room);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(now()!.last, 'a' * room);
    });

    testWidgets('two taps save once', (tester) async {
      await app.pump(tester, at: page);
      await tester.tap(find.text('Tell it something'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), 'Has two cats.');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.tap(find.text('Save'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(app.asked, hasLength(1));
      expect(tester.takeException(), isNull);
      expect(find.byType(MemoryPage), findsOneWidget);
    });

    testWidgets('one is forgotten where it is corrected', (tester) async {
      await app.pump(tester, at: page);
      await tester.tap(find.text('Allergic to hazelnuts.'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Forget'));
      await tester.pumpAndSettle();
      expect(now(), hasLength(2));
      expect(find.byType(EditableText), findsNothing);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(now()![1], 'Allergic to hazelnuts.');
    });

    testWidgets('can be read again after a failure', (tester) async {
      app.thisPhone.agents.unreadable = const Trouble(TroubleKind.broken);
      await app.pump(tester, at: page);
      expect(find.text('Something went wrong.'), findsOneWidget);
      app.thisPhone.agents.unreadable = null;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Allergic to hazelnuts.'), findsOneWidget);
    });

    testWidgets('the agent writes while the page is open', (tester) async {
      await app.pump(tester, at: page);
      app.thisPhone.agents.remembered[user] = ['Moved to Lisbon.'];
      app.thisPhone.agents.changes.add('default');
      await tester.pumpAndSettle();
      expect(find.text('Moved to Lisbon.'), findsOneWidget);
    });

    testWidgets('says what the agent does with it', (tester) async {
      const writes = 'Molty writes here by itself and reads it';
      const off = 'Molty writes nothing here by itself, because “Memory” is';
      final all = app.thisPhone.agents.all;
      await app.pump(tester, at: page);
      await tester.scrollUntilVisible(find.textContaining(writes), 200);

      // Elsewhere, first for all agents, then for this one.
      app.thisPhone.settings['approvals.tools'] = {'memory': 'deny'};
      await tester.pumpAndSettle();
      expect(find.textContaining(writes), findsNothing);
      await tester.reach(find.textContaining(off));
      expect(app.opened, isA<AskingSpot>());
      await leave(tester);
      app.thisPhone.settings['approvals.tools'] = null;
      all.value = [
        for (final agent in all.value)
          agent.copyWith(disabledToolsets: const {'memory'}),
      ];
      await tester.pumpAndSettle();
      await tester.reach(find.textContaining(off));
      expect(app.opened, isA<AbilitiesSpot>());
    });

    testWidgets('says that a part is not read', (tester) async {
      app.thisPhone.settings['memory.memory_enabled'] = false;
      await app.pump(tester, at: page);
      await tester.scrollUntilVisible(find.byType(FcProgress).first, 200);
      expect(
        find.textContaining('Molty doesn’t read this', skipOffstage: false),
        findsOneWidget,
      );
      expect(find.textContaining('reads it before every chat'), findsNothing);
    });

    testWidgets('nothing yet', (tester) async {
      await app.pump(tester, at: at(const [MemorySpot('phone', 'nova')]));
      expect(
        find.text('Nova doesn’t know anything about you yet'),
        findsOneWidget,
      );
      expect(find.byType(FcProgress), findsNothing);
    });
  });
}
