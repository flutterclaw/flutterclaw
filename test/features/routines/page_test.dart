import 'package:fc_design/fc_design.dart';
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

    testWidgets('delete leaves the page', (tester) async {
      final app = await showRoutines(
        tester,
        at: pagePlace('phone', 'briefing'),
      );
      await tapOn(tester, buttonNamed('Delete routine'));
      await tapOn(tester, buttonNamed('Delete'));
      expect(app.navigator.place.trailOf(Destination.routines), isEmpty);
      expect(
        bookOf(app).all.value.map((routine) => routine.id),
        isNot(contains('briefing')),
      );
    });

    testWidgets('one that is gone says so', (tester) async {
      await showRoutines(tester, at: pagePlace('phone', 'nope'));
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
}
