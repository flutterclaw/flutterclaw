import 'package:fc_llm/fc_llm.dart' show LlmException, LlmFailure;
import 'package:flutter_test/flutter_test.dart';

import '../../support/app_harness.dart';
import 'helpers.dart';

/// Lets the account of the samples fail with [problem].
void _break(TestApp app, LlmFailure? problem, {bool isConnected = true}) =>
    app.thisPhone.accounts.all.value = [
      accountNamed(
        'anthropic',
        'Anthropic',
        isConnected: isConnected,
        problem: problem == null ? null : LlmException(problem, 'no'),
      ),
    ];

void main() {
  group('the list', () {
    Future<TestApp> list(
      WidgetTester tester,
      LlmFailure? problem, {
      bool isConnected = true,
    }) => showRoutines(
      tester,
      prepare: (app) => _break(app, problem, isConnected: isConnected),
    );

    testWidgets('leads to the account that is refused, and then runs again', (
      tester,
    ) async {
      final app = await list(tester, LlmFailure.auth);
      expect(buttonNamed('Run again'), findsNothing);
      await tapOn(tester, buttonNamed('Open account'));
      expect(app.navigator.place.covers.single.trail, [
        const AccountsSpot(),
        const AccountSpot('anthropic'),
      ]);
      app.navigator.uncover();
      await tester.pumpAndSettle();
      await tapOn(tester, buttonNamed('Run again'));
      expect(bookOf(app).started, ['flights']);
    });

    testWidgets('leads to where one pays, or to another model', (tester) async {
      final app = await list(tester, LlmFailure.billing);
      expect(buttonNamed('Choose another model'), findsOneWidget);
      await tester.shoot('routines/attention-credit');
      await tapOn(tester, buttonNamed('Open billing'));
      expect(app.outside.calls.single, startsWith('browse https://'));
      expect(buttonNamed('Run again'), findsOneWidget);
    });

    testWidgets('leads to an account when there is none', (tester) async {
      final app = await list(tester, null, isConnected: false);
      await tapOn(tester, buttonNamed('Connect an account'));
      expect(app.navigator.place.covers.single, isA<AddAccountCover>());
    });

    testWidgets('runs again when the limit passes by itself', (tester) async {
      await list(tester, LlmFailure.rateLimit);
      expect(buttonNamed('Run again'), findsOneWidget);
      expect(buttonNamed('Open account'), findsNothing);
    });
  });

  group('the page', () {
    Future<TestApp> page(WidgetTester tester, FailureKind kind) => showRoutines(
      tester,
      at: pagePlace('phone', 'flights'),
      prepare: (app) {
        final book = bookOf(app);
        book.history['flights'] = [
          RoutineRun(
            id: 'run',
            result: RoutineResult.failed,
            startedAt: DateTime(2026, 3, 18, 9),
            chat: const ChatRef(
              machineId: 'phone',
              agentId: 'nova',
              chatId: 'run',
            ),
          ),
        ];
        app.fleet
            .find('phone')!
            .addChat(
              agentId: 'nova',
              chatId: 'run',
              items: [ChatFailure(id: 'f', kind: kind, provider: 'anthropic')],
            );
      },
    );

    testWidgets('opens the account itself', (tester) async {
      final app = await page(tester, FailureKind.accountRefused);
      await tapOn(tester, buttonNamed('Open account'));
      expect(
        app.navigator.place.covers.single.trail.last,
        const AccountSpot('anthropic'),
      );
    });

    testWidgets('without credit it leads to where one pays', (tester) async {
      final app = await page(tester, FailureKind.noCredit);
      expect(buttonNamed('Change the routine'), findsNothing);
      await tapOn(tester, buttonNamed('Open billing'));
      expect(app.outside.calls.single, startsWith('browse https://'));
    });

    testWidgets('another model is chosen at once, and nothing else changes', (
      tester,
    ) async {
      final app = await page(tester, FailureKind.modelUnavailable);
      final before = routineOf(app, 'flights');
      final option = app.fleet
          .find('phone')!
          .models
          .menu
          .value
          .options
          .lastWhere((option) => option.id != before.model);
      await tapOn(tester, buttonNamed('Choose another model'));
      await tapOn(tester, find.text(option.name));
      final after = routineOf(app, 'flights');
      expect(after.model, option.id);
      expect(after.prompt, before.prompt);
      expect(after.timing, before.timing);
      expect(
        find.text('“Prices to Lisbon” uses ${option.name} now'),
        findsOneWidget,
      );
      // The notice stays when the user leaves the page.
      app.navigator.go(Destination.routines);
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Run again').last);
      expect(bookOf(app).started, ['flights']);
    });
  });
}
