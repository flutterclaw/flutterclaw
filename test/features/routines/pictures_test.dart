import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/app_harness.dart';
import 'helpers.dart';

const _list = Place(destination: Destination.routines);

Place _routine(String machine, String id) => Place(
  destination: Destination.routines,
  trails: {
    Destination.routines: [RoutineSpot(machine, id)],
  },
);

Place _editor([String? machine, String? id]) => Place(
  destination: Destination.routines,
  covers: [RoutineCover(machineId: machine, routineId: id)],
);

/// The last run of the briefing has a chat with an answer, and wanted to use the
/// calendar.
void _withResult(TestApp app) => app.fleet
    .find('phone')!
    .addChat(
      agentId: 'default',
      chatId: 'briefing-run-0',
      items: const [
        Work(
          id: 'w',
          entries: [
            ToolStep(
              id: 's',
              tool: 'calendar',
              state: StepState.failed,
              output:
                  'Nobody is here to allow calendar. The user can allow it for '
                  'this routine in its settings.',
            ),
          ],
        ),
        AgentReply(
          id: 'a',
          text:
              '**12 °C and dry**, with sun from noon on.\n\n'
              '- Left over from yesterday: the letter to the bank\n'
              '- The parcel is at the neighbors',
        ),
      ],
    );

/// Brings [finder] to the middle of the screen, away from the bars, and taps it.
Future<void> _tapOn(WidgetTester tester, Finder finder) async {
  await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Every way to look at the editor that its texts and buttons have to stand.
const _hard = [
  AppLooks.glass,
  AppLooks.materialDark,
  FcLook(
    DesignLanguage.glass,
    size: Size(320, 693),
    direction: TextDirection.rtl,
  ),
  FcLook(DesignLanguage.glass, textScale: 3.1),
];

const _small = [
  AppLooks.glass,
  AppLooks.materialDark,
  AppLooks.materialLargeText,
];

void main() {
  Future<TestApp> show(
    WidgetTester tester,
    Place at,
    FcLook look, {
    void Function(TestApp app)? prepare,
  }) async {
    final app = TestApp()..fillWithSamples();
    prepare?.call(app);
    await app.pump(tester, at: at, look: look, picture: true);
    expect(tester.takeException(), isNull);
    return app;
  }

  for (final look in AppLooks.all) {
    testWidgets('list, ${look.name}', (tester) async {
      await show(tester, _list, look);
      await tester.shoot('routines/list ${look.name}');
    });

    testWidgets('routine, ${look.name}', (tester) async {
      await show(tester, _routine('phone', 'briefing'), look);
      await tester.shoot('routines/routine ${look.name}');
    });

    testWidgets('new, ${look.name}', (tester) async {
      await show(tester, _editor(), look);
      await tester.shoot('routines/new ${look.name}');
    });
  }

  for (final (look, targets) in [
    (AppLooks.glass, iOSTapTargetGuideline),
    (AppLooks.material, androidTapTargetGuideline),
    (AppLooks.materialDark, androidTapTargetGuideline),
  ]) {
    testWidgets('main pages can be used by touch and ear, ${look.name}', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      for (final place in [_list, _routine('phone', 'briefing'), _editor()]) {
        final app = TestApp()..fillWithSamples();
        await app.pump(tester, at: place, look: look);
        await expectLater(tester, meetsGuideline(targets));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        // Nothing moves while nothing happens. A focused field blinks.
        if (app.navigator.place.covers.isEmpty) {
          expect(tester.binding.hasScheduledFrame, isFalse, reason: '$place');
        }
        await tester.pumpWidget(const SizedBox.shrink());
      }
      handle.dispose();
    });
  }

  for (final look in _hard) {
    Future<void> kind(WidgetTester tester, String name) async {
      await _tapOn(tester, find.text(shownWords.routinesRepeat));
      await _tapOn(tester, find.text(name).last);
    }

    testWidgets('result, ${look.name}', (tester) async {
      await show(
        tester,
        _routine('phone', 'briefing'),
        look,
        prepare: _withResult,
      );
      await tester.shoot('routines/result ${look.name}');
    });

    testWidgets('days, ${look.name}', (tester) async {
      await show(tester, _editor(), look);
      await kind(tester, shownWords.routinesKindDays);
      await tester.shoot('routines/days ${look.name}');
    });

    testWidgets('interval, ${look.name}', (tester) async {
      await show(tester, _editor(), look);
      await kind(tester, shownWords.routinesKindInterval);
      await _tapOn(tester, find.text(shownWords.routinesOnlyHours));
      await tester.shoot('routines/interval ${look.name}');
    });

    testWidgets('permissions, ${look.name}', (tester) async {
      await show(
        tester,
        _editor('phone', 'briefing'),
        look,
        prepare: _withResult,
      );
      await _tapOn(tester, find.text(shownWords.routinesMayMore));
      await tester.shoot('routines/may ${look.name}');
    });

    testWidgets('days of the month, ${look.name}', (tester) async {
      await show(tester, _editor(), look);
      await kind(tester, shownWords.routinesKindMonthly);
      await _tapOn(tester, find.text(shownWords.routinesMonthDays));
      await _tapOn(tester, find.text('15').last);
      await tester.shoot('routines/month ${look.name}');
    });
  }

  for (final look in _small) {
    testWidgets('a run that goes on, ${look.name}', (tester) async {
      void prepare(TestApp app) => bookOf(app)
        ..all.value = [
          Routine(
            machineId: 'phone',
            agentId: 'default',
            id: 'news',
            name: 'Morning news',
            prompt: 'What happened in the world?',
            timing: const RunByCron('0 7 * * *'),
            nextRunAt: DateTime(2026, 3, 19, 7),
            lastRunAt: DateTime(2026, 3, 18, 9, 40),
            lastResult: RoutineResult.running,
            repeatLimit: 10,
            runCount: 4,
            unreadCount: 2,
            lastChange: RoutineChange(
              by: 'Studio Mac',
              at: DateTime(2026, 3, 17, 8),
            ),
          ),
        ]
        ..history['news'] = [
          RoutineRun(
            id: 'one',
            result: RoutineResult.running,
            startedAt: DateTime(2026, 3, 18, 9, 40),
          ),
          RoutineRun(
            id: 'two',
            result: RoutineResult.ok,
            startedAt: DateTime(2026, 3, 18, 7),
            summary: 'Nothing that cannot wait.',
            isUnread: true,
          ),
          RoutineRun(
            id: 'three',
            result: RoutineResult.stopped,
            startedAt: DateTime(2026, 3, 17, 7),
            isUnread: true,
          ),
        ];
      await show(tester, _list, look, prepare: prepare);
      await tester.shoot('routines/running list ${look.name}');
      await tester.pumpWidget(const SizedBox.shrink());
      await show(tester, _routine('phone', 'news'), look, prepare: prepare);
      await tester.shoot('routines/running ${look.name}');
      await tester.scrollUntilVisible(
        find.text('Studio Mac'),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.shoot('routines/running end ${look.name}');
    });

    testWidgets('waiting and by hand, ${look.name}', (tester) async {
      void prepare(TestApp app) => bookOf(app).all.value = [
        Routine(
          machineId: 'phone',
          agentId: 'default',
          id: 'briefing',
          name: 'Morning briefing',
          timing: const RunByCron('30 7 * * 1-5'),
          nextRunAt: DateTime(2026, 3, 18, 7, 30),
          waitingFor: const RoutineWait(RoutineWaitKind.emptyBattery),
        ),
        const Routine(
          machineId: 'phone',
          agentId: 'default',
          id: 'tidy',
          name: 'Tidy up my notes',
          prompt: 'Sort the notes of this week.',
          timing: RunByHand(),
        ),
      ];
      await show(tester, _list, look, prepare: prepare);
      await tester.shoot('routines/waiting ${look.name}');
      await tester.pumpWidget(const SizedBox.shrink());
      await show(tester, _routine('phone', 'briefing'), look, prepare: prepare);
      await tester.shoot('routines/waiting page ${look.name}');
      await tester.pumpWidget(const SizedBox.shrink());
      await show(tester, _routine('phone', 'tidy'), look, prepare: prepare);
      await tester.shoot('routines/by hand ${look.name}');
    });

    testWidgets('routine that failed, ${look.name}', (tester) async {
      await show(tester, _routine('phone', 'flights'), look);
      await tester.shoot('routines/failed ${look.name}');
    });

    testWidgets('routine of another clock, ${look.name}', (tester) async {
      await show(tester, _routine('studio', 'backup'), look);
      await tester.shoot('routines/backup ${look.name}');
    });

    testWidgets('edit, ${look.name}', (tester) async {
      await show(tester, _editor('phone', 'briefing'), look);
      await tester.ensureVisible(find.text(shownWords.routinesMore));
      await tester.pumpAndSettle();
      await tester.tap(find.text(shownWords.routinesMore));
      await tester.pumpAndSettle();
      await tester.shoot('routines/edit ${look.name}');
    });

    testWidgets('cron, ${look.name}', (tester) async {
      await show(tester, _editor('studio', 'backup'), look);
      await _tapOn(tester, find.text(shownWords.routinesKindDaily));
      await _tapOn(tester, find.text(shownWords.routinesKindCron).last);
      await tester.enterText(
        find.byType(EditableText).at(1),
        '*/15 9-17 * * 1-5',
      );
      await tester.pumpAndSettle();
      await tester.drag(
        find.byType(CustomScrollView).last,
        const Offset(0, -260),
      );
      await tester.pumpAndSettle();
      await tester.shoot('routines/cron ${look.name}');
    });

    testWidgets('empty, ${look.name}', (tester) async {
      final app = TestApp();
      await app.pump(tester, at: _list, look: look, picture: true);
      expect(tester.takeException(), isNull);
      await tester.shoot('routines/empty ${look.name}');
    });

    testWidgets('not reachable, ${look.name}', (tester) async {
      final app = await show(tester, _list, look);
      app.studio.link.value = LinkWaiting(
        trouble: const Trouble(TroubleKind.unreachable),
        retryAt: DateTime(2027),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      await tester.shoot('routines/away ${look.name}');
    });
  }
}
