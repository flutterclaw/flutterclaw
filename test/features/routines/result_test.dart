import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/app_harness.dart';
import 'helpers.dart';

void main() {
  /// The page of the briefing whose last run ended with [items].
  Future<TestApp> page(
    WidgetTester tester,
    List<TimelineItem> items, {
    RoutineResult result = RoutineResult.ok,
    String? error,
    bool isAndroid = true,
    bool isEnabled = true,
  }) => showRoutines(
    tester,
    at: pagePlace('phone', 'briefing'),
    isAndroid: isAndroid,
    prepare: (app) {
      final book = bookOf(app);
      book.all.value = [
        Routine(
          machineId: 'phone',
          agentId: 'default',
          id: 'briefing',
          name: 'Morning briefing',
          timing: const RunByCron('30 7 * * 1-5'),
          lastRunAt: DateTime(2026, 3, 18, 7, 30),
          lastResult: result,
          lastError: error,
          isEnabled: isEnabled,
        ),
      ];
      book.history['briefing'] = [
        RoutineRun(
          id: 'run',
          result: result,
          startedAt: DateTime(2026, 3, 18, 7, 30),
          error: error,
          chat: const ChatRef(
            machineId: 'phone',
            agentId: 'default',
            chatId: 'run',
          ),
        ),
      ];
      app.fleet
          .find('phone')!
          .addChat(agentId: 'default', chatId: 'run', items: items);
    },
  );

  testWidgets('what a program said stands behind Details', (tester) async {
    const raw =
        'RuntimeError: provider_chain failed\n  File "/srv/agent/run.py"';
    await page(tester, const [], result: RoutineResult.failed, error: raw);
    expect(find.textContaining('provider_chain'), findsNothing);

    await tapOn(tester, buttonNamed('Details'));
    expect(find.text(raw), findsOneWidget);
    await tapOn(tester, buttonNamed('OK'));

    // The row leads to the chat, so its menu has the details.
    // The symbol of the tone stands in front of the word, in the same text.
    final failed = find.textContaining('Failed');
    await tester.scrollUntilVisible(
      failed,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(failed);
    await tester.pumpAndSettle();
    expect(find.textContaining('provider_chain'), findsNothing);
    await tester.longPress(failed);
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Details').last);
    expect(find.text(raw), findsOneWidget);
  });

  testWidgets('a routine that was paused because it failed says why', (
    tester,
  ) async {
    await page(
      tester,
      const [ChatFailure(id: 'f', kind: FailureKind.accountRefused)],
      result: RoutineResult.failed,
      isEnabled: false,
    );
    expect(find.text('The last run failed'), findsOneWidget);
    expect(buttonNamed('Open accounts'), findsOneWidget);
    expect(buttonNamed('Resume'), findsOneWidget);
  });

  testWidgets('the last answer can be read, with its time and its chat', (
    tester,
  ) async {
    final app = await page(tester, const [
      AgentReply(id: '1', text: 'Let me look.'),
      AgentReply(id: '2', text: '**Rain** until noon.'),
    ]);
    expect(find.text('Last result'), findsOneWidget);
    expect(
      find.textContaining('Rain until noon.', findRichText: true),
      findsWidgets,
    );
    expect(find.text('Let me look.'), findsNothing);
    expect(find.text('Today, 7:30\u202fAM'), findsWidgets);
    await tapOn(tester, rowNamed('Open the chat'));
    expect(
      app.navigator.place.trailOf(Destination.routines).last,
      isA<ChatSpot>(),
    );
  });

  testWidgets('a long answer is folded', (tester) async {
    final long = [for (var i = 0; i < 90; i++) 'Sentence number $i.'].join(' ');
    await page(tester, [AgentReply(id: '1', text: long)]);
    final end = find.textContaining('number 89', findRichText: true);
    expect(end, findsNothing);
    await tapOn(tester, buttonNamed('Show all'));
    expect(end, findsWidgets);
  });

  testWidgets('silence is said in words', (tester) async {
    await page(tester, const [AgentReply(id: '1', text: '[SILENT]')]);
    expect(find.text('It had nothing to tell you.'), findsOneWidget);
    expect(find.textContaining('SILENT'), findsNothing);
  });

  testWidgets('silence with a remark is silence', (tester) async {
    await page(tester, const [
      AgentReply(id: '1', text: 'Nothing has changed.\n\n[SILENT]'),
    ]);
    expect(find.text('It had nothing to tell you.'), findsOneWidget);
    expect(find.textContaining('SILENT'), findsNothing);
  });

  testWidgets('a failure says what helps and leads there', (tester) async {
    final app = await page(
      tester,
      const [ChatFailure(id: 'f', kind: FailureKind.accountRefused)],
      result: RoutineResult.failed,
      error: '401 invalid x-api-key',
    );
    expect(
      find.textContaining('replace the key, then run the routine again'),
      findsOneWidget,
    );
    expect(find.text('401 invalid x-api-key'), findsWidgets);
    // No empty result below.
    expect(find.text('It ended without an answer.'), findsNothing);
    await tapOn(tester, buttonNamed('Open accounts'));
    expect(app.navigator.place.covers.single, isA<SettingsCover>());
  });

  testWidgets('an answer that could not be sent is still there', (
    tester,
  ) async {
    await page(
      tester,
      const [AgentReply(id: '1', text: 'Rain until noon.')],
      result: RoutineResult.failed,
      error: 'telegram: chat not found',
    );
    expect(find.textContaining('see below'), findsOneWidget);
    expect(
      find.textContaining('Rain until noon.', findRichText: true),
      findsWidgets,
    );
  });

  testWidgets('an agent that says it could not do it is heard, without the '
      'sign it uses for that', (tester) async {
    await page(
      tester,
      const [AgentReply(id: '1', text: '[CRON_FAILURE] The site is down.')],
      result: RoutineResult.failed,
      error: 'The site is down.',
    );
    expect(
      find.text(
        'The agent could not finish this task. Why is explained below.',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('CRON_FAILURE', findRichText: true),
      findsNothing,
    );
    expect(
      find.textContaining('The site is down.', findRichText: true),
      findsWidgets,
    );
  });

  testWidgets('iOS says that it stopped the run', (tester) async {
    await page(
      tester,
      const [ChatFailure(id: 'f', kind: FailureKind.interrupted)],
      result: RoutineResult.failed,
      isAndroid: false,
    );
    expect(find.textContaining('iOS stopped it'), findsOneWidget);
  });

  group('one that is due and waits', () {
    Routine waiting(RoutineWait? wait) => Routine(
      machineId: 'phone',
      agentId: 'default',
      id: 'briefing',
      name: 'Morning briefing',
      timing: const RunByCron('30 7 * * 1-5'),
      nextRunAt: DateTime(2026, 3, 18, 7, 30),
      waitingFor: wait,
    );

    testWidgets('says why in the list', (tester) async {
      final app = await showRoutines(
        tester,
        prepare: (app) => bookOf(app).all.value = [waiting(null)],
      );
      expect(find.textContaining('Due now'), findsOneWidget);
      for (final (kind, said) in [
        (RoutineWaitKind.emptyBattery, 'Waits for the battery'),
        (RoutineWaitKind.overheated, 'Waits for the phone to cool down'),
        (RoutineWaitKind.offline, 'Waits for the network'),
        (RoutineWaitKind.busy, 'Waits until the agent has time'),
        (RoutineWaitKind.offHours, 'Waits for the working hours'),
        (RoutineWaitKind.other, 'Waits: maintenance'),
      ]) {
        bookOf(app).all.value = [
          waiting(RoutineWait(kind, text: 'maintenance')),
        ];
        await tester.pumpAndSettle();
        expect(find.textContaining(said), findsOneWidget, reason: '$kind');
      }
    });

    testWidgets('says on its page what to do', (tester) async {
      await showRoutines(
        tester,
        at: pagePlace('phone', 'briefing'),
        prepare: (app) => bookOf(app).all.value = [
          waiting(const RoutineWait(RoutineWaitKind.emptyBattery)),
        ],
      );
      expect(
        find.text(
          'The battery is almost empty. The routine starts by itself when the '
          'phone is charging. “Run now” starts it right away.',
        ),
        findsOneWidget,
      );
    });
  });

  testWidgets('one that only the user starts has a button for it', (
    tester,
  ) async {
    final app = await showRoutines(
      tester,
      prepare: (app) => bookOf(app).all.value = const [
        Routine(
          machineId: 'phone',
          agentId: 'default',
          id: 'hand',
          name: 'Tidy up',
          timing: RunByHand(),
        ),
      ],
    );
    expect(find.text('When you start them'), findsOneWidget);
    expect(switchOf('Tidy up'), findsNothing);
    await tapOn(tester, find.byTooltip('Start Tidy up'));
    expect(bookOf(app).started, ['hand']);
  });

  group('a result that its messenger refused', () {
    const answer = AgentReply(
      id: '1',
      text: 'The storm reaches the north coast tonight.',
      delivery: Undelivered(
        channel: 'telegram',
        state: UndeliveredState.failed,
        reason: 'chat not found',
      ),
    );

    testWidgets('can be read, and sent again without a new run', (
      tester,
    ) async {
      final app = await page(
        tester,
        const [answer],
        result: RoutineResult.notSent,
        error: 'chat not found',
      );
      expect(find.text('The last run failed'), findsNothing);
      expect(buttonNamed('Run again'), findsNothing);
      expect(find.text('Not sent to Telegram: chat not found'), findsOneWidget);
      expect(
        find.textContaining('The storm reaches', findRichText: true),
        findsWidgets,
      );
      expect(buttonNamed('Change the routine'), findsOneWidget);
      await tester.shoot('routines/result_not_sent');
      await tapOn(tester, buttonNamed('Send again'));
      expect(
        app.thisPhone.calls,
        contains('send the result of briefing again'),
      );
      expect(bookOf(app).calls, isNot(contains('run briefing')));
      expect(
        find.text('Sending the result of “Morning briefing” again'),
        findsOneWidget,
      );
    });

    testWidgets('only waits while the messenger is not connected', (
      tester,
    ) async {
      await page(tester, const [
        AgentReply(
          id: '1',
          text: 'The storm is over.',
          delivery: Undelivered(
            channel: 'telegram',
            state: UndeliveredState.waiting,
          ),
        ),
      ]);
      expect(
        find.textContaining('Not sent yet: Telegram is not connected.'),
        findsOneWidget,
      );
      expect(buttonNamed('Send again'), findsNothing);
    });

    testWidgets('needs attention, without running it again', (tester) async {
      await showRoutines(
        tester,
        prepare: (app) => bookOf(app).all.value = [
          Routine(
            machineId: 'phone',
            agentId: 'default',
            id: 'briefing',
            name: 'Morning briefing',
            timing: const RunByCron('30 7 * * 1-5'),
            lastRunAt: DateTime(2026, 3, 18, 7, 30),
            lastResult: RoutineResult.notSent,
            lastError: 'chat not found',
          ),
        ],
      );
      expect(find.text('Needs attention'), findsOneWidget);
      expect(
        find.text('Last result was not sent\nchat not found'),
        findsOneWidget,
      );
      expect(buttonNamed('Send again'), findsOneWidget);
      expect(buttonNamed('Run again'), findsNothing);
      await tester.shoot('routines/attention_not_sent');
    });
  });
}
