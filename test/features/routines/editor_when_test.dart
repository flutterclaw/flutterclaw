import 'package:fc_design/fc_design.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/app_harness.dart';
import 'helpers.dart';

/// What the editor made.
String expressionOf(TestApp app, [String machine = 'phone']) =>
    (bookOf(app, machine).all.value.last.timing as RunByCron).expression;

void main() {
  Future<TestApp> editor(WidgetTester tester, {bool isAndroid = true}) async {
    final app = await showRoutines(
      tester,
      at: editorPlace(),
      samples: false,
      isAndroid: isAndroid,
    );
    await typeInto(tester, 'What should it do?', 'Say hello');
    return app;
  }

  testWidgets('every two hours between 9 and 18, only on workdays', (
    tester,
  ) async {
    final app = await editor(tester);
    await repeat(tester, 'At intervals');
    await typeInto(tester, 'Interval', '2');
    await tapOn(tester, rowNamed('Unit'));
    await tapOn(tester, buttonNamed('Hours'));
    await tapOn(tester, dayNamed('Saturday'));
    await tapOn(tester, dayNamed('Sunday'));
    await tapOn(tester, find.text('Only between certain hours'));
    expect(rowNamed('From'), findsOneWidget);
    await tapOn(tester, rowNamed('Until'));
    await tapOn(tester, find.widgetWithText(FcChip, '8:00\u202fPM'));
    await tapOn(tester, buttonNamed('Add'));
    expect(expressionOf(app), '0 9-20/2 * * 1-5');
  });

  testWidgets('hours that do not fit are explained and not saved', (
    tester,
  ) async {
    final app = await editor(tester);
    await repeat(tester, 'At intervals');
    await typeInto(tester, 'Interval', '45');
    expect(find.textContaining('choose 5, 10'), findsNothing);
    await tapOn(tester, find.text('Only between certain hours'));
    expect(
      find.text(
        'If you limit the hours or days, choose 5, 10, 15, 20 or 30 minutes.',
      ),
      findsOneWidget,
    );
    await tapOn(tester, buttonNamed('Add'));
    expect(bookOf(app).all.value, isEmpty);
  });

  testWidgets('several days of the month, and some months', (tester) async {
    final app = await editor(tester);
    await repeat(tester, 'Every month');
    await tapOn(tester, rowNamed('Days of the month'));
    await tapOn(tester, dayNamed('15'));
    await tapOn(tester, dayNamed('31'));
    await tester.tapAt(const Offset(200, 20));
    await tester.pumpAndSettle();
    expect(find.text('1, 15 and 31'), findsOneWidget);
    expect(
      find.text('Months without such a day are left out.'),
      findsOneWidget,
    );
    await tapOn(tester, buttonNamed('Add'));
    expect(expressionOf(app), '0 9 1,15,31 * *');
  });

  testWidgets('days keep their places, and months can be left out', (
    tester,
  ) async {
    final app = await editor(tester);
    await repeat(tester, 'Every month');
    await tapOn(tester, rowNamed('Days of the month'));
    final before = tester.getCenter(dayNamed('31'));
    await tapOn(tester, dayNamed('2'));
    expect(tester.getCenter(dayNamed('31')), before);
    await tester.tapAt(const Offset(200, 20));
    await tester.pumpAndSettle();
    await tapOn(tester, rowNamed('Months'));
    for (final month in ['February', 'August']) {
      await tapOn(tester, find.widgetWithText(FcCheckRow, month));
    }
    await tester.tapAt(const Offset(200, 20));
    await tester.pumpAndSettle();
    await tapOn(tester, buttonNamed('Add'));
    expect(expressionOf(app), '0 9 1,2 1,3,4,5,6,7,9,10,11,12 *');
  });

  testWidgets('no day of the month is a problem that is said', (tester) async {
    final app = await editor(tester);
    await repeat(tester, 'Every month');
    await tapOn(tester, rowNamed('Days of the month'));
    await tapOn(tester, dayNamed('1'));
    await tester.tapAt(const Offset(200, 20));
    await tester.pumpAndSettle();
    expect(find.text('Choose at least one day.'), findsOneWidget);
    await tapOn(tester, buttonNamed('Add'));
    expect(bookOf(app).all.value, isEmpty);
  });

  testWidgets('a second time of the day, which can be taken away', (
    tester,
  ) async {
    final app = await editor(tester);
    await tapOn(tester, buttonNamed('Add a time'));
    // The picker starts an hour later.
    await tapOn(tester, buttonNamed('OK'));
    expect(find.text('10:00\u202fAM'), findsOneWidget);
    await tapOn(tester, find.byTooltip('Remove 9:00\u202fAM'));
    expect(find.text('9:00\u202fAM'), findsNothing);
    await tapOn(tester, buttonNamed('Add'));
    expect(expressionOf(app), '0 10 * * *');
  });

  testWidgets('one that only the user starts is never on', (tester) async {
    final app = await editor(tester);
    await repeat(tester, 'Only when I start it');
    expect(find.textContaining('It never runs by itself'), findsOneWidget);
    await tapOn(tester, buttonNamed('Add'));
    final made = bookOf(app).all.value.single;
    expect(made.timing, isA<RunByHand>());
    expect(made.isEnabled, isTrue);
    // Its page offers to start it, and nothing that would schedule it.
    expect(find.text('Only when you start it'), findsWidgets);
    expect(buttonNamed('Run now'), findsOneWidget);
    expect(buttonNamed('Resume'), findsNothing);
    expect(find.textContaining('Paused'), findsNothing);
    expect(find.text('Next runs'), findsNothing);
  });

  testWidgets('one that was started by hand and gets a time is turned on', (
    tester,
  ) async {
    final app = await showRoutines(
      tester,
      at: editorPlace('phone', 'hand'),
      prepare: (app) => bookOf(app).all.value = const [
        Routine(
          machineId: 'phone',
          agentId: 'default',
          id: 'hand',
          name: 'By hand',
          prompt: 'Say hello',
          timing: RunByHand(),
        ),
      ],
    );
    await repeat(tester, 'Every day');
    await tapOn(tester, buttonNamed('Save'));
    expect(routineOf(app, 'hand').isEnabled, isTrue);
    expect(expressionOf(app), '0 9 * * *');
  });

  testWidgets('one that repeats can end after a number of runs', (
    tester,
  ) async {
    final app = await editor(tester);
    await repeat(tester, 'Every day');
    await tapOn(tester, rowNamed('More options'));
    await tapOn(tester, rowNamed('Ends'));
    await tapOn(tester, buttonNamed('After a number of runs…'));
    await tapOn(tester, buttonNamed('10'));
    expect(find.text('After 10 runs'), findsOneWidget);
    // One that runs once ends anyway.
    await repeat(tester, 'Once');
    expect(find.text('Ends'), findsNothing);
    await repeat(tester, 'Every day');
    await tapOn(tester, buttonNamed('Add'));
    expect(bookOf(app).all.value.single.repeatLimit, 10);
  });

  testWidgets('one that is over and gets a new time runs again', (
    tester,
  ) async {
    final app = await showRoutines(
      tester,
      at: editorPlace('phone', 'over'),
      prepare: (app) => bookOf(app).all.value = [
        Routine(
          machineId: 'phone',
          agentId: 'default',
          id: 'over',
          name: 'Over',
          prompt: 'Say hello',
          timing: RunOnce(DateTime(2026, 3, 16, 10)),
          isEnabled: false,
          isDone: true,
        ),
      ],
    );
    await repeat(tester, 'Every day');
    await tapOn(tester, buttonNamed('Save'));
    expect(routineOf(app, 'over').isEnabled, isTrue);
  });

  group('the next run of an interval that is there already', () {
    Future<void> open(
      WidgetTester tester, {
      String machine = 'phone',
      DateTime? countsFrom,
      DateTime? lastRunAt,
    }) async {
      await showRoutines(
        tester,
        at: editorPlace(machine, 'water'),
        prepare: (app) => bookOf(app, machine).all.value = [
          Routine(
            machineId: machine,
            agentId: machine == 'phone' ? 'default' : 'rune',
            id: 'water',
            name: 'Water',
            timing: const RunEvery(Duration(hours: 6)),
            countsFrom: countsFrom,
            lastRunAt: lastRunAt,
            nextRunAt: DateTime(2026, 3, 18, 14, 10),
          ),
        ],
      );
    }

    testWidgets('unchanged, it is what the machine says', (tester) async {
      await open(tester);
      expect(find.textContaining('Next: today, 2:10\u202fPM'), findsOneWidget);
    });

    testWidgets('changed, it keeps its beat on this phone', (tester) async {
      await open(tester, countsFrom: DateTime(2026, 3, 17, 8, 10));
      await typeInto(tester, 'Interval', '4');
      expect(find.textContaining('Next: today, 12:10\u202fPM'), findsOneWidget);
    });

    testWidgets('changed, Hermes counts from the change', (tester) async {
      await open(tester, machine: 'studio');
      await typeInto(tester, 'Interval', '4');
      expect(find.textContaining('Next: today, 1:41\u202fPM'), findsOneWidget);
    });
  });

  group('the clock', () {
    testWidgets('a machine elsewhere shows both times', (tester) async {
      await showRoutines(
        tester,
        at: editorPlace('studio'),
        prepare: (app) {
          // It runs at 7:00 what is due here three hours earlier.
          bookOf(app, 'studio').all.value = [
            Routine(
              machineId: 'studio',
              agentId: 'rune',
              id: 'early',
              name: 'Early',
              timing: const RunByCron('0 7 * * *'),
              nextRunAt: DateTime(2026, 3, 19, 4),
            ),
          ];
        },
      );
      expect(
        find.textContaining(
          'Next: tomorrow, 6:00\u202fAM\n'
          '9:00\u202fAM by the clock on Studio Mac\n'
          'The times follow the clock on Studio Mac.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('nothing is promised when it is not known', (tester) async {
      await showRoutines(
        tester,
        at: editorPlace('studio'),
        prepare: (app) => bookOf(app, 'studio').all.value = const [],
      );
      expect(
        find.text('The times follow the clock on Studio Mac.'),
        findsOneWidget,
      );
      expect(find.textContaining('Next:'), findsNothing);
    });

    testWidgets('iOS keeps no time while the app is closed', (tester) async {
      await editor(tester, isAndroid: false);
      expect(
        find.textContaining('When iOS has closed the app'),
        findsOneWidget,
      );
      expect(find.textContaining('server mode open'), findsOneWidget);
      await repeat(tester, 'Only when I start it');
      expect(find.textContaining('When iOS has closed the app'), findsNothing);
    });

    testWidgets('Android can be a little late', (tester) async {
      await editor(tester);
      expect(find.textContaining('up to 10 minutes late'), findsOneWidget);
    });
  });
}
