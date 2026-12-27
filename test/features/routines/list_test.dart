import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/app_harness.dart';
import 'flaky.dart';
import 'helpers.dart';

void main() {
  group('the list', () {
    testWidgets('groups by what matters and folds what is over', (
      tester,
    ) async {
      await showRoutines(tester);
      for (final header in ['Needs attention', 'Scheduled', 'Paused']) {
        expect(find.text(header), findsOneWidget, reason: header);
      }
      double topOf(String text) => tester.getTopLeft(find.text(text)).dy;
      expect(topOf('Prices to Lisbon'), lessThan(topOf('Scheduled')));
      // The next one first: the plants at 18:00, then the backup at 3:00.
      expect(topOf('Water the plants'), lessThan(topOf('Check the backup')));
      expect(topOf('Check the backup'), lessThan(topOf('Morning briefing')));
      expect(topOf('Weekly review'), greaterThan(topOf('Paused')));
      expect(find.text('Passport'), findsNothing);
      await tapOn(tester, rowNamed('Finished'));
      expect(find.text('Passport'), findsOneWidget);
      await tapOn(tester, rowNamed('Finished'));
      expect(find.text('Passport'), findsNothing);
    });

    testWidgets('a row says who, when in words and how it went', (
      tester,
    ) async {
      await showRoutines(tester);
      expect(
        find.text(
          'Weekdays at 7:30\u202fAM\n'
          'Molty · Tomorrow, 7:30\u202fAM',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('(Berlin time)\nRune · Studio Mac\n'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Every 3 days\nMolty · Today'),
        findsOneWidget,
      );
    });

    testWidgets('a failure says why and can be run again', (tester) async {
      final app = await showRoutines(tester);
      expect(
        find.text('The provider has a limit that was reached.'),
        findsOneWidget,
      );
      await tapOn(tester, buttonNamed('Run again'));
      expect(bookOf(app).started, ['flights']);
      expect(find.text('“Prices to Lisbon” is running'), findsOneWidget);
    });

    testWidgets('the switch pauses, and the notice takes it back', (
      tester,
    ) async {
      final app = await showRoutines(tester);
      await tapOn(tester, switchOf('Morning briefing'));
      expect(routineOf(app, 'briefing').isEnabled, isFalse);
      expect(find.text('“Morning briefing” is paused'), findsOneWidget);
      await tapOn(tester, buttonNamed('Undo'));
      expect(routineOf(app, 'briefing').isEnabled, isTrue);
    });

    testWidgets('delete asks first and says what is lost', (tester) async {
      final app = await showRoutines(tester);
      Future<void> delete() async {
        await tester.longPress(find.text('Water the plants'));
        await tester.pumpAndSettle();
        await tapOn(tester, buttonNamed('Delete'));
      }

      await delete();
      expect(find.text('Delete “Water the plants”?'), findsOneWidget);
      expect(
        find.text('It won’t run again. This can’t be undone.'),
        findsOneWidget,
      );
      await tapOn(tester, buttonNamed('Cancel'));
      expect(routineOf(app, 'plants').name, 'Water the plants');
      await delete();
      await tapOn(tester, buttonNamed('Delete'));
      expect(
        bookOf(app).all.value.map((routine) => routine.id),
        isNot(contains('plants')),
      );
      expect(find.text('Water the plants'), findsNothing);
    });

    testWidgets('a machine without routines does not appear', (tester) async {
      await showRoutines(
        tester,
        prepare: (app) => app.studio.info.value = const MachineInfo(
          name: 'Studio Mac',
          abilities: {Ability.search},
        ),
      );
      expect(find.text('Check the backup'), findsNothing);
      expect(find.text('Morning briefing'), findsOneWidget);
    });

    testWidgets('what cannot be changed is not offered', (tester) async {
      await showRoutines(
        tester,
        prepare: (app) => app.studio.info.value = const MachineInfo(
          name: 'Studio Mac',
          abilities: {Ability.routines},
        ),
      );
      expect(switchOf('Check the backup'), findsNothing);
      await tester.longPress(find.text('Check the backup'));
      await tester.pumpAndSettle();
      expect(find.text('Run now'), findsOneWidget);
      expect(find.text('Delete'), findsNothing);
      expect(find.text('Edit'), findsNothing);
      expect(find.text('Pause'), findsNothing);
    });

    testWidgets('a chosen machine without routines leads back to all', (
      tester,
    ) async {
      final app = await showRoutines(
        tester,
        prepare: (app) {
          app.preferences.machine.value = 'studio';
          app.studio.info.value = const MachineInfo(name: 'Studio Mac');
        },
      );
      expect(find.text('Studio Mac can’t run routines'), findsOneWidget);
      expect(find.text('New routine'), findsNothing);
      await tapOn(tester, buttonNamed('Show all machines'));
      expect(app.preferences.machine.value, isNull);
      expect(find.text('Morning briefing'), findsOneWidget);
    });

    testWidgets('a machine that is away keeps what it said', (tester) async {
      final app = await showRoutines(tester);
      app.studio.link.value = LinkWaiting(
        trouble: const Trouble(TroubleKind.unreachable),
        retryAt: DateTime(2027),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(
        find.text('Studio Mac isn’t answering. This is what it last said.'),
        findsOneWidget,
      );
      expect(find.text('Check the backup'), findsOneWidget);
    });

    testWidgets('follows what the machine changes while it is open', (
      tester,
    ) async {
      final app = await showRoutines(tester);
      final book = bookOf(app);
      book.all.value = [
        for (final routine in book.all.value)
          if (routine.id != 'flights') routine,
      ];
      await tester.pumpAndSettle();
      expect(find.text('Needs attention'), findsNothing);
      expect(find.text('Prices to Lisbon'), findsNothing);
    });

    testWidgets('gray shapes while it is on its way, then what to do', (
      tester,
    ) async {
      final app = TestApp();
      final gate = Completer<void>();
      final book = await pumpFlaky(
        tester,
        app,
        at: listPlace,
        prepare: (book) => book.gate = gate,
        settle: false,
      );
      await tester.pump();
      expect(find.byType(FcSkeleton), findsNothing);
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(FcSkeleton), findsOneWidget);
      expect(find.byType(FcEmpty), findsNothing);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Let an agent do it for you'), findsOneWidget);
      expect(book.calls, ['refresh']);
    });

    testWidgets('what could not be read can be tried again', (tester) async {
      final app = TestApp();
      final book = await pumpFlaky(
        tester,
        app,
        at: listPlace,
        prepare: (book) =>
            book.nextTrouble = const Trouble(TroubleKind.timeout),
      );
      expect(
        find.text('The routines of This phone couldn’t be loaded.'),
        findsOneWidget,
      );
      expect(find.byType(FcEmpty), findsNothing);
      await tapOn(tester, buttonNamed('Try again'));
      expect(find.byType(FcEmpty), findsOneWidget);
      expect(book.calls, ['refresh', 'refresh']);
    });

    testWidgets('a switch that fails stays where it was and says why', (
      tester,
    ) async {
      final app = TestApp()..fillPhone();
      final book = await pumpFlaky(tester, app, at: listPlace);
      book.nextTrouble = const Trouble(TroubleKind.timeout);
      await tapOn(tester, switchOf('Morning briefing'));
      expect(
        tester.widget<FcSwitch>(switchOf('Morning briefing')).value,
        isTrue,
      );
      expect(find.textContaining('paused'), findsNothing);
      expect(find.byType(FcNoticeInset), findsNothing);
      expect(book.calls, contains('setEnabled briefing false'));
    });

    testWidgets('a row opens its page', (tester) async {
      final app = await showRoutines(tester);
      await tapOn(tester, find.text('Morning briefing'));
      expect(app.navigator.place.trailOf(Destination.routines), [
        const RoutineSpot('phone', 'briefing'),
      ]);
    });

    testWidgets('an example opens the editor filled in', (tester) async {
      final app = await showRoutines(tester, samples: false);
      await tapOn(tester, find.text('Weekly review'));
      expect(app.navigator.place.covers, [const RoutineCover()]);
      expect(
        find.text(
          'Look back at my week: what I finished, what is still open and what '
          'comes next.',
        ),
        findsOneWidget,
      );
      await tapOn(tester, buttonNamed('Add'));
      final made = bookOf(app).all.value.single;
      expect(made.name, 'Weekly review');
      expect((made.timing as RunByCron).expression, '0 17 * * 5');
      expect(app.navigator.place.covers, isEmpty);
      expect(app.navigator.place.trailOf(Destination.routines), [
        RoutineSpot('phone', made.id),
      ]);
    });
  });

  group('under strain', () {
    testWidgets('a second tap does not run it twice', (tester) async {
      final app = TestApp()..fillPhone();
      final book = await pumpFlaky(
        tester,
        app,
        at: pagePlace('phone', 'briefing'),
      );
      final gate = Completer<void>();
      book.gate = gate;
      await tester.tap(buttonNamed('Run now'));
      await tester.pump();
      await tester.tap(find.byType(FcButton).first, warnIfMissed: false);
      gate.complete();
      await tester.pumpAndSettle();
      expect(book.calls.where((call) => call.startsWith('run ')), [
        'run briefing',
      ]);
    });

    testWidgets('a second tap does not add it twice', (tester) async {
      final app = TestApp();
      final book = await pumpFlaky(tester, app, at: editorPlace());
      await typeInto(tester, 'What should it do?', 'Say hello');
      final gate = Completer<void>();
      book.gate = gate;
      await tester.tap(buttonNamed('Add'));
      await tester.pump();
      await tester.tap(buttonNamed('Add'), warnIfMissed: false);
      gate.complete();
      await tester.pumpAndSettle();
      expect(
        book.calls.where((call) => call.startsWith('create')),
        hasLength(1),
      );
    });

    testWidgets('hundreds of routines with long and foreign names', (
      tester,
    ) async {
      final app = TestApp();
      bookOf(app).all.value = [
        for (var i = 0; i < 400; i++)
          Routine(
            machineId: 'phone',
            agentId: 'default',
            id: 'r$i',
            name: switch (i % 3) {
              0 => 'A very long name that goes on and on, number $i ' * 3,
              1 => 'תזכורת יומית $i',
              _ => '🌱🪴 $i',
            },
            timing: const RunEvery(Duration(hours: 2)),
            nextRunAt: DateTime(2026, 3, 18, 12).add(Duration(minutes: i)),
          ),
      ];
      await app.pump(tester, at: listPlace, look: AppLooks.materialLargeText);
      expect(tester.takeException(), isNull);
      // Only what can be seen is built.
      expect(find.byType(FcSwitch).evaluate().length, lessThan(30));
      expect(tester.binding.hasScheduledFrame, isFalse);
    });
  });
}
