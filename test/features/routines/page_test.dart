import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/routines/routine_page.dart';

import '../../support/app_harness.dart';
import 'helpers.dart';

void main() {
  group('the page', () {
    testWidgets('says when, what, next runs and history', (tester) async {
      await showRoutines(tester, at: pagePlace('phone', 'briefing'));
      final page = find.byType(RoutinePage);
      for (final text in [
        'Weekdays at 7:30\u202fAM',
        'Molty · This phone',
        'What it does',
        'Next runs',
        'Tomorrow, 7:30\u202fAM',
        'Friday, 7:30\u202fAM',
        'Monday, 7:30\u202fAM',
        'A chat of its own',
        'History',
      ]) {
        expect(
          find.descendant(of: page, matching: find.text(text)),
          findsWidgets,
          reason: text,
        );
      }
      expect(
        find.textContaining(
          'The provider did not answer in time.',
          findRichText: true,
        ),
        findsOneWidget,
      );
    });

    testWidgets('a run opens its chat', (tester) async {
      final app = await showRoutines(
        tester,
        at: pagePlace('phone', 'briefing'),
      );
      await tapOn(tester, rowNamed('Today, 7:30\u202fAM'));
      expect(
        app.navigator.place.trailOf(Destination.routines).last,
        const ChatSpot(
          ChatRef(
            machineId: 'phone',
            agentId: 'default',
            chatId: 'briefing-run-0',
          ),
        ),
      );
    });

    testWidgets('run now, pause and resume', (tester) async {
      final app = await showRoutines(
        tester,
        at: pagePlace('phone', 'briefing'),
      );
      await tapOn(tester, buttonNamed('Run now'));
      expect(bookOf(app).started, ['briefing']);
      await tapOn(tester, buttonNamed('Pause'));
      expect(routineOf(app, 'briefing').isEnabled, isFalse);
      expect(
        find.text('Paused. It won’t run until you turn it on.'),
        findsOneWidget,
      );
      expect(find.text('Next runs'), findsNothing);
      await tapOn(tester, buttonNamed('Resume'));
      expect(routineOf(app, 'briefing').isEnabled, isTrue);
    });

    testWidgets('delete leaves the page and says when it did not work', (
      tester,
    ) async {
      final app = await showRoutines(
        tester,
        at: pagePlace('phone', 'briefing'),
      );
      await tapOn(tester, buttonNamed('Delete routine'));
      expect(app.navigator.place.trailOf(Destination.routines), isEmpty);
      expect(find.text('Morning briefing'), findsNothing);
      bookOf(app).nextTrouble = const Trouble(TroubleKind.timeout);
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('“Morning briefing” wasn’t deleted.'),
        findsOneWidget,
      );
      expect(find.text('Morning briefing'), findsOneWidget);
      await tester.pump(const Duration(seconds: 11));
    });

    Routine running({RoutineResult result = RoutineResult.running}) => Routine(
      machineId: 'phone',
      agentId: 'default',
      id: 'news',
      name: 'News',
      timing: const RunEvery(Duration(days: 1)),
      lastRunAt: DateTime(2026, 3, 18, 9),
      lastResult: result,
      repeatLimit: 10,
      runCount: 4,
      unreadCount: 1,
      lastChange: RoutineChange(by: 'Tablet', at: DateTime(2026, 3, 17, 8)),
    );

    testWidgets('a run is stopped', (tester) async {
      final app = await showRoutines(
        tester,
        at: pagePlace('phone', 'news'),
        prepare: (app) => bookOf(app).all.value = [running()],
      );
      expect(buttonNamed('Run now'), findsNothing);
      await tapOn(tester, buttonNamed('Stop'));
      expect(bookOf(app).calls, contains('stop news'));
      expect(find.text('“News” was stopped'), findsOneWidget);
      expect(buttonNamed('Run now'), findsOneWidget);
      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('where a machine cannot stop it, nothing offers to', (
      tester,
    ) async {
      await showRoutines(
        tester,
        at: pagePlace('phone', 'news'),
        prepare: (app) => bookOf(app)
          ..canStop = false
          ..all.value = [running()],
      );
      expect(buttonNamed('Stop'), findsNothing);
      expect(buttonNamed('Run now'), findsOneWidget);
    });

    testWidgets('says when it ends, who changed it, and what is new', (
      tester,
    ) async {
      final app = await showRoutines(
        tester,
        at: pagePlace('phone', 'news'),
        prepare: (app) => bookOf(app)
          ..all.value = [running(result: RoutineResult.stopped)]
          ..history['news'] = [
            RoutineRun(
              id: 'one',
              result: RoutineResult.stopped,
              startedAt: DateTime(2026, 3, 18, 9),
              isUnread: true,
            ),
          ],
      );
      expect(find.text('After 10 runs'), findsOneWidget);
      expect(find.text('4 runs so far'), findsOneWidget);
      expect(find.text('Tablet'), findsOneWidget);
      expect(find.textContaining('It was stopped before'), findsOneWidget);
      // Seen now, and still marked while the page is open.
      expect(routineOf(app, 'news').unreadCount, 0);
      expect(find.text('New · Stopped'), findsOneWidget);
    });

    testWidgets('one that is gone says so', (tester) async {
      await showRoutines(tester, at: pagePlace('phone', 'nope'));
      expect(find.text('This routine is gone'), findsOneWidget);
    });

    // A notification of a result opens this page right after the start of the app.
    testWidgets('one that cannot be read yet is not called gone', (
      tester,
    ) async {
      final app = TestApp()..fillWithSamples();
      final book = bookOf(app);
      final routine = routineOf(app, 'briefing');
      final link = app.fleet.find('phone')!.link
        ..value = const LinkConnecting();
      book
        ..all.value = const []
        ..trouble = const Trouble(TroubleKind.unreachable);
      await app.pump(tester, at: pagePlace('phone', 'briefing'), settle: false);
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(FcSkeleton), findsWidgets);
      expect(find.text('This routine is gone'), findsNothing);

      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(find.text('This routine is gone'), findsNothing);
      expect(
        find.text('The routines on this phone couldn’t be loaded.'),
        findsOneWidget,
      );

      book
        ..trouble = null
        ..put(routine);
      link.value = const LinkUp();
      await tester.pumpAndSettle();
      expect(find.text('What it does'), findsWidgets);
    });

    testWidgets('one whose machine refuses can be asked again', (tester) async {
      final app = TestApp()..fillWithSamples();
      final book = bookOf(app)..trouble = const Trouble(TroubleKind.timeout);
      await app.pump(tester, at: pagePlace('phone', 'nope'));
      expect(find.text('This routine is gone'), findsNothing);
      book.trouble = null;
      await tapOn(tester, buttonNamed('Try again'));
      expect(find.text('This routine is gone'), findsOneWidget);
    });

    testWidgets('what this app cannot edit is said and not offered', (
      tester,
    ) async {
      await showRoutines(
        tester,
        at: pagePlace('studio', 'script'),
        prepare: (app) => bookOf(app, 'studio').all.value = const [
          Routine(
            machineId: 'studio',
            agentId: 'rune',
            id: 'script',
            name: 'Watch the door',
            timing: RunOtherwise('at sunrise'),
            canEdit: false,
          ),
        ],
      );
      expect(find.text('at sunrise'), findsOneWidget);
      expect(find.textContaining('Change it on Studio Mac.'), findsOneWidget);
      expect(find.byType(FcIconButton), findsNothing);
      expect(buttonNamed('Edit'), findsNothing);
      expect(buttonNamed('Run now'), findsOneWidget);
    });
  });

  testWidgets('the buttons keep their words in one line in any language', (
    tester,
  ) async {
    for (final language in ['de', 'fr', 'ru', 'pt']) {
      await (TestApp()..fillWithSamples()).pump(
        tester,
        at: pagePlace('phone', 'briefing'),
        look: AppLooks.glass,
        locale: Locale(language),
      );
      final buttons = find.descendant(
        of: find.byType(ButtonRow),
        matching: find.byType(FcButton),
      );
      expect(buttons, findsNWidgets(2));
      for (final button in buttons.evaluate()) {
        expect(button.size!.height, 44, reason: language);
      }
    }
  });
}
