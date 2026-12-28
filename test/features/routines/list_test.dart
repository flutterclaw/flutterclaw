import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart' show FcObstacles;
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';

import '../../support/app_harness.dart';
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
      expect(find.textContaining('(Berlin time)\nRune · '), findsOneWidget);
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

    testWidgets('delete hides it until the notice has gone', (tester) async {
      final app = await showRoutines(tester);
      Future<void> delete() async {
        await tester.longPress(find.text('Water the plants'));
        await tester.pumpAndSettle();
        await tapOn(tester, buttonNamed('Delete'));
      }

      bool isDeleted() => bookOf(app).calls.contains('delete plants');
      await delete();
      expect(find.text('“Water the plants” was deleted'), findsOneWidget);
      expect(find.text('Water the plants'), findsNothing);
      await tapOn(tester, buttonNamed('Undo'));
      expect(find.text('Water the plants'), findsOneWidget);
      await tester.pump(const Duration(seconds: 11));
      expect(isDeleted(), isFalse);

      await delete();
      expect(isDeleted(), isFalse);
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(isDeleted(), isTrue);
      expect(find.text('Water the plants'), findsNothing);
    });

    testWidgets('delete does not wait for a notice nobody sees', (
      tester,
    ) async {
      final app = await showRoutines(tester);
      await tester.longPress(find.text('Water the plants'));
      await tester.pumpAndSettle();
      await tapOn(tester, buttonNamed('Delete'));
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump();
      expect(bookOf(app).calls, contains('delete plants'));
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(
        bookOf(app).calls.where((call) => call == 'delete plants'),
        hasLength(1),
      );
    });

    testWidgets('what only a developer understands is not in the list', (
      tester,
    ) async {
      await showRoutines(
        tester,
        prepare: (app) => bookOf(app).all.value = [
          Routine(
            machineId: 'phone',
            agentId: 'default',
            id: 'news',
            name: 'News',
            timing: const RunByCron('0 9 * * *'),
            lastRunAt: DateTime(2026, 3, 18, 9),
            lastResult: RoutineResult.failed,
            lastError: 'RuntimeError: Error code: 500 - {"a": 1}',
          ),
        ],
      );
      expect(find.textContaining('RuntimeError'), findsNothing);
      expect(find.text('Last run failed'), findsOneWidget);
      expect(tester.findObstacles(target: 0), isEmpty);
    });

    testWidgets('new results are counted in the row', (tester) async {
      await showRoutines(
        tester,
        prepare: (app) => bookOf(app).all.value = const [
          Routine(
            machineId: 'phone',
            agentId: 'default',
            id: 'news',
            name: 'News',
            timing: RunByHand(),
            unreadCount: 2,
          ),
        ],
      );
      expect(find.textContaining('2 new results'), findsOneWidget);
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
      final book = await pumpWithBook(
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
      final book = await pumpWithBook(
        tester,
        app,
        at: listPlace,
        prepare: (book) =>
            book.nextTrouble = const Trouble(TroubleKind.timeout),
      );
      expect(
        find.text('The routines on this phone couldn’t be loaded.'),
        findsOneWidget,
      );
      expect(find.byType(FcEmpty), findsNothing);
      await tapOn(tester, buttonNamed('Try again'));
      expect(find.byType(FcEmpty), findsOneWidget);
      expect(book.calls, ['refresh', 'refresh']);
    });

    testWidgets('a phone that is still starting is waited for', (tester) async {
      final app = TestApp();
      final link = app.fleet.find('phone')!.link
        ..value = const LinkConnecting();
      final book = await pumpWithBook(
        tester,
        app,
        at: listPlace,
        prepare: (book) =>
            book.nextTrouble = const Trouble(TroubleKind.unreachable),
        settle: false,
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(FcSkeleton), findsOneWidget);
      expect(find.textContaining('couldn’t be loaded'), findsNothing);
      link.value = const LinkUp();
      await tester.pumpAndSettle();
      expect(find.text('Let an agent do it for you'), findsOneWidget);
      expect(book.calls, ['refresh', 'refresh']);
    });

    testWidgets('a machine that comes while it is asked is asked again', (
      tester,
    ) async {
      final app = TestApp();
      final link = app.fleet.find('phone')!.link
        ..value = const LinkConnecting();
      final gate = Completer<void>();
      final book = await pumpWithBook(
        tester,
        app,
        at: listPlace,
        prepare: (book) => book
          ..gate = gate
          ..nextTrouble = const Trouble(TroubleKind.unreachable),
        settle: false,
      );
      await tester.pump();
      link.value = const LinkUp();
      await tester.pump();
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Let an agent do it for you'), findsOneWidget);
      expect(book.calls, ['refresh', 'refresh']);
    });

    testWidgets('one that does not come is away, not on its way', (
      tester,
    ) async {
      final app = TestApp();
      app.fleet.find('phone')!.link.value = const LinkConnecting();
      await pumpWithBook(
        tester,
        app,
        at: listPlace,
        prepare: (book) =>
            book.nextTrouble = const Trouble(TroubleKind.unreachable),
        settle: false,
      );
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(find.byType(FcSkeleton), findsNothing);
      expect(find.textContaining('isn’t answering'), findsOneWidget);
    });

    testWidgets('a switch that fails stays where it was and says why', (
      tester,
    ) async {
      final app = TestApp()..fillPhone();
      final book = await pumpWithBook(tester, app, at: listPlace);
      book.nextTrouble = const Trouble(TroubleKind.timeout);
      await tapOn(tester, switchOf('Morning briefing'));
      expect(
        tester.widget<FcSwitch>(switchOf('Morning briefing')).value,
        isTrue,
      );
      expect(find.textContaining('paused'), findsNothing);
      expect(find.text('Undo'), findsNothing);
      expect(find.text('That took too long.'), findsOneWidget);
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
      final book = await pumpWithBook(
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
      final book = await pumpWithBook(tester, app, at: editorPlace());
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
