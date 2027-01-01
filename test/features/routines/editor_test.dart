import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/routines/edit_routine.dart';

import '../../support/app_harness.dart';
import 'helpers.dart';

void main() {
  group('the editor', () {
    testWidgets('a new routine needs to be told what to do', (tester) async {
      final app = await showRoutines(tester, at: editorPlace(), samples: false);
      await tapOn(tester, buttonNamed('Add'));
      expect(find.text('Say what it should do.'), findsOneWidget);
      expect(bookOf(app).all.value, isEmpty);
      expect(app.navigator.place.covers, hasLength(1));
    });

    testWidgets('takes days of the week and names the routine', (tester) async {
      final app = await showRoutines(tester, at: editorPlace(), samples: false);
      await typeInto(
        tester,
        'What should it do?',
        'Water the plants on the balcony. Tell me which.',
      );
      await tapOn(tester, rowNamed('Repeat'));
      await tapOn(tester, buttonNamed('On certain days'));
      // From Monday to Friday is chosen; take away all but Monday and add Sunday.
      for (final day in [
        'Tuesday',
        'Wednesday',
        'Thursday',
        'Friday',
        'Sunday',
      ]) {
        await tapOn(tester, dayNamed(day));
      }
      await tapOn(tester, buttonNamed('Add'));
      final made = bookOf(app).all.value.single;
      expect((made.timing as RunByCron).expression, '0 9 * * 0,1');
      expect(made.name, 'Water the plants on the balcony');
      expect(made.agentId, 'default');
    });

    testWidgets('a week without days is not taken', (tester) async {
      final app = await showRoutines(tester, at: editorPlace(), samples: false);
      await typeInto(tester, 'What should it do?', 'Say hello');
      await tapOn(tester, rowNamed('Repeat'));
      await tapOn(tester, buttonNamed('On certain days'));
      for (final day in [
        'Monday',
        'Tuesday',
        'Wednesday',
        'Thursday',
        'Friday',
      ]) {
        await tapOn(tester, dayNamed(day));
      }
      expect(find.text('Choose at least one day.'), findsOneWidget);
      await tapOn(tester, buttonNamed('Add'));
      expect(bookOf(app).all.value, isEmpty);
    });

    testWidgets('an interval', (tester) async {
      final app = await showRoutines(tester, at: editorPlace(), samples: false);
      await typeInto(tester, 'What should it do?', 'Look at the oven');
      await tapOn(tester, rowNamed('Repeat'));
      await tapOn(tester, buttonNamed('At intervals'));
      await typeInto(tester, 'Interval', '0');
      expect(
        find.text(
          'Enter a number of at least 1. The longest time is one year.',
        ),
        findsOneWidget,
      );
      await typeInto(tester, 'Interval', '2');
      await tapOn(tester, rowNamed('Unit'));
      await tapOn(tester, buttonNamed('Hours'));
      await tapOn(tester, buttonNamed('Add'));
      expect(
        (bookOf(app).all.value.single.timing as RunEvery).interval,
        const Duration(hours: 2),
      );
    });

    testWidgets('an expression is explained while it is typed', (tester) async {
      final app = await showRoutines(tester, at: editorPlace(), samples: false);
      await typeInto(tester, 'What should it do?', 'Check the oven');
      await tapOn(tester, rowNamed('Repeat'));
      await tapOn(tester, buttonNamed('Cron expression'));
      // It begins with what was chosen before.
      expect(find.text('0 9 * * *'), findsOneWidget);
      await typeInto(tester, 'Expression', '0 25 * * *');
      expect(find.text('The hour “25” isn’t valid.'), findsOneWidget);
      await typeInto(tester, 'Expression', '*/15 9-17 * * 1-5');
      expect(
        find.text(
          'Every 15 minutes from 9:00\u202fAM to 5:45\u202fPM, on weekdays',
        ),
        findsOneWidget,
      );
      // Today is Wednesday, 9:41.
      expect(find.text('Today, 9:45\u202fAM'), findsOneWidget);
      expect(find.text('Today, 10:00\u202fAM'), findsOneWidget);
      expect(find.text('Today, 10:15\u202fAM'), findsOneWidget);
      await tapOn(tester, buttonNamed('Add'));
      expect(
        (bookOf(app).all.value.single.timing as RunByCron).expression,
        '*/15 9-17 * * 1-5',
      );
    });

    testWidgets('a schedule that is not touched stays as written', (
      tester,
    ) async {
      final app = await showRoutines(
        tester,
        at: editorPlace('phone', 'briefing'),
        prepare: (app) => bookOf(app).all.value = const [
          Routine(
            machineId: 'phone',
            agentId: 'default',
            id: 'briefing',
            name: 'Morning briefing',
            prompt: 'Weather.',
            timing: RunByCron('30 7 * * mon-fri'),
          ),
        ],
      );
      await typeInto(tester, 'What should it do?', 'Weather and appointments.');
      await tapOn(tester, buttonNamed('Save'));
      await tapOn(tester, buttonNamed('Save without'));
      final saved = routineOf(app, 'briefing');
      expect(saved.prompt, 'Weather and appointments.');
      expect(saved.name, 'Morning briefing');
      expect((saved.timing as RunByCron).expression, '30 7 * * mon-fri');
      expect(app.navigator.place.covers, isEmpty);
    });

    testWidgets('changes are not lost without asking', (tester) async {
      final app = await showRoutines(
        tester,
        at: editorPlace('phone', 'briefing'),
      );
      await typeInto(tester, 'What should it do?', 'Something else');
      await app.navigator.popRoute();
      await tester.pumpAndSettle();
      expect(find.text('Discard your changes?'), findsOneWidget);
      await tapOn(tester, buttonNamed('Keep editing'));
      expect(app.navigator.place.covers, hasLength(1));
      expect(find.text('Something else'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Cancel'));
      await tapOn(tester, buttonNamed('Discard'));
      expect(app.navigator.place.covers, isEmpty);
      expect(
        routineOf(app, 'briefing').prompt,
        startsWith('Tell me the weather'),
      );
    });

    testWidgets('without changes it closes at once', (tester) async {
      final app = await showRoutines(
        tester,
        at: editorPlace('phone', 'briefing'),
      );
      await app.navigator.popRoute();
      await tester.pumpAndSettle();
      expect(find.text('Discard your changes?'), findsNothing);
      expect(app.navigator.place.covers, isEmpty);
    });

    testWidgets('a save that fails keeps what was written', (tester) async {
      final app = TestApp()..fillPhone();
      final book = await pumpWithBook(
        tester,
        app,
        at: editorPlace('phone', 'briefing'),
      );
      await typeInto(tester, 'What should it do?', 'Something else');
      book.nextTrouble = const Trouble(TroubleKind.timeout);
      await tapOn(tester, buttonNamed('Save'));
      expect(find.byType(EditRoutine), findsOneWidget);
      expect(find.text('Something else'), findsOneWidget);
      expect(
        routineOf(app, 'briefing').prompt,
        startsWith('Tell me the weather'),
      );
      await tapOn(tester, buttonNamed('Save'));
      expect(routineOf(app, 'briefing').prompt, 'Something else');
      expect(book.calls.where((call) => call.startsWith('save')), hasLength(2));
    });

    testWidgets('one that is deleted elsewhere keeps what was written', (
      tester,
    ) async {
      final app = await showRoutines(
        tester,
        at: editorPlace('phone', 'briefing'),
      );
      await typeInto(tester, 'What should it do?', 'Only the weather');
      bookOf(app).all.value = [
        for (final routine in bookOf(app).all.value)
          if (routine.id != 'briefing') routine,
      ];
      await tester.pumpAndSettle();
      expect(
        find.text('This routine was deleted in the meantime.'),
        findsOneWidget,
      );
      expect(find.text('Only the weather'), findsOneWidget);
      await tapOn(tester, buttonNamed('Save'));
      expect(
        bookOf(app).all.value.where((routine) => routine.id == 'briefing'),
        isEmpty,
      );
    });

    testWidgets('has one kind of arrow at the end of its rows on iOS', (
      tester,
    ) async {
      final app = TestApp(isAndroid: false)..fillWithSamples();
      await app.pump(
        tester,
        at: editorPlace('phone', 'briefing'),
        look: const FcLook(DesignLanguage.glass, size: Size(402, 2000)),
      );
      await tapOn(tester, find.text('More options'));
      (double?, Color?) lookOf(FcIcon arrow) => {
        for (final view in tester.widgetList<FcIconView>(
          find.byType(FcIconView),
        ))
          if (view.icon == arrow) (view.size, view.color),
      }.single;
      expect(lookOf(FcIcon.unfold), lookOf(FcIcon.next));
    });

    testWidgets('agent, result and name are folded away', (tester) async {
      final app = await showRoutines(tester, at: editorPlace('studio'));
      expect(find.text('Vera · A chat of its own'), findsOneWidget);
      await typeInto(tester, 'What should it do?', 'Sum up the day');
      await tapOn(tester, rowNamed('More options'));
      await tapOn(tester, rowNamed('Agent'));
      await tapOn(tester, find.widgetWithText(FcCheckRow, 'Rune'));
      await typeInto(tester, 'Name', 'Evening');
      await tapOn(tester, rowNamed('Send the result to'));
      await tapOn(tester, buttonNamed('Somewhere else…'));
      await tester.enterText(find.byType(EditableText).last, 'telegram:12');
      await tapOn(tester, buttonNamed('Use'));
      expect(find.text('Telegram · 12'), findsOneWidget);
      await tapOn(tester, buttonNamed('Add'));
      final made = bookOf(app, 'studio').all.value.last;
      expect(made.name, 'Evening');
      expect(made.agentId, 'rune');
      expect(made.deliverTo, 'telegram:12');
    });
  });
}
