import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/app_harness.dart';
import 'outside_samples.dart';

const _inbox = Place(destination: Destination.inbox);

void main() {
  // Made inside of each test: what is made in setUp lives outside of its time,
  // and its streams would never arrive.
  TestApp? made;
  TestApp app() => made ??= TestApp()..fillWithSamples();
  setUp(() => made = null);

  Future<void> open(WidgetTester tester) async {
    await app().pump(tester, at: _inbox, settle: false, look: _tall);
    await tester.rest();
  }

  void onlyAsks() {
    app().thisPhone.connections.signIns.value = const [];
    app().thisPhone.channels.requests.value = const [];
  }

  void onlyUpdates() {
    onlyAsks();
    for (final machine in app().fleet.machines.value) {
      machine.asks.value = const [];
    }
  }

  group('what needs the user', () {
    testWidgets('one is open, those with little time first', (tester) async {
      await open(tester);
      expect(find.byType(FcApprovalCard), findsNothing);
      expect(find.text('27'), findsOne);
      expect(find.text('Ben wants to write to your agents'), findsOne);
      expect(find.text('Let them write'), findsNothing);
    });

    testWidgets('a tap opens another one', (tester) async {
      await open(tester);
      await tester.tap(find.text('Ben wants to write to your agents'));
      await tester.rest();
      expect(find.text('Let them write'), findsOne);
      expect(find.text('27'), findsNothing);
    });

    testWidgets('an answer opens the next one, which ignores a double tap', (
      tester,
    ) async {
      onlyAsks();
      // Two of the same kind in a row, whose buttons are in the same place.
      for (final machine in app().fleet.machines.value) {
        machine.asks.value = const [];
      }
      app().machine.asks.value = [
        for (final id in ['one', 'two'])
          ApprovalAsk(
            id: id,
            chat: ChatRef(machineId: 'phone', agentId: 'default', chatId: id),
            askedAt: app().now.subtract(const Duration(minutes: 1)),
            subject: ApprovalSubject.command,
            toolName: 'terminal',
            action: 'git push',
            choices: const [ApprovalChoice.once, ApprovalChoice.deny],
          ),
      ];
      await open(tester);
      final allow = find.widgetWithText(FcButton, 'Allow once');
      expect(app().fleet.asks.value, hasLength(2));
      await tester.tap(allow);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
      expect(app().fleet.asks.value, hasLength(1));
      expect(allow, findsOne);
      await tester.tap(allow, warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 100));
      expect(app().fleet.asks.value, hasLength(1));
      await tester.rest();
      await tester.tap(allow);
      await tester.rest();
      expect(app().fleet.asks.value, isEmpty);
    });

    testWidgets('requests of two machines can have the same id', (
      tester,
    ) async {
      onlyAsks();
      for (final machine in [app().machine, app().studio]) {
        machine.asks.value = [
          ApprovalAsk(
            id: 'approval-1',
            chat: ChatRef(
              machineId: machine.id,
              agentId: machine.agents.all.value.first.id,
              chatId: 'chat',
            ),
            askedAt: app().now.subtract(const Duration(minutes: 1)),
            subject: ApprovalSubject.command,
            toolName: 'terminal',
            action: 'git push',
            choices: const [ApprovalChoice.once, ApprovalChoice.deny],
          ),
        ];
      }
      await open(tester);
      expect(tester.takeException(), isNull);
      final allow = find.widgetWithText(FcButton, 'Allow once');
      expect(app().fleet.asks.value, hasLength(2));
      expect(allow, findsOne);
      await tester.tap(allow);
      await tester.rest();
      expect(app().fleet.asks.value, hasLength(1));
      expect(allow, findsOne);
      await tester.tap(allow);
      await tester.rest();
      expect(app().fleet.asks.value, isEmpty);
    });

    testWidgets('a new request that comes above does not get the tap', (
      tester,
    ) async {
      app().thisPhone.connections.signIns.value = const [];
      app().fleet.machines.value.cast<FakeMachine>().forEach(
        (machine) => machine.asks.value = const [],
      );
      await open(tester);
      app().thisPhone.connections.pairings.value = [pairingSample()];
      await tester.pump();
      await tester.pump();
      // The card has moved, so nothing is answered for a moment.
      await tester.tap(find.text('Let them write'), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 100));
      expect(app().thisPhone.calls, isEmpty);
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Let them write'));
      await tester.pump();
      expect(app().thisPhone.calls, ['sender sender-1 true']);
      await tester.rest();
    });

    testWidgets('says who answered when it was somebody else', (tester) async {
      onlyAsks();
      await open(tester);
      final ask = app().fleet.asks.value.first as ApprovalAsk;
      final machine = app().fleet.find(ask.chat.machineId)!;
      machine
          .chatOf(ask.chat)!
          .settle(ask, choice: ApprovalChoice.deny, by: 'Hermes Desktop');
      await tester.rest();
      expect(find.textContaining('Hermes Desktop didn’t allow it'), findsOne);
      await tester.pump(const Duration(seconds: 10));
      await tester.rest();
    });

    testWidgets('says nothing about an answer given here', (tester) async {
      onlyAsks();
      await open(tester);
      final ask = app().fleet.asks.value.first as ApprovalAsk;
      app().fleet
          .find(ask.chat.machineId)!
          .chatOf(ask.chat)!
          .settle(ask, choice: ApprovalChoice.once);
      await tester.rest();
      expect(find.textContaining('allowed it'), findsNothing);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('leads to the chat of a request', (tester) async {
      onlyAsks();
      await open(tester);
      final ask = app().fleet.asks.value.first;
      await tester.ensureVisible(find.text('Open chat'));
      await tester.tap(find.text('Open chat'));
      await tester.rest();
      expect(app().navigator.place.trails[Destination.inbox], [
        ChatSpot(ask.chat),
      ]);
    });
  });

  group('updates', () {
    testWidgets('show what routines brought, and lead to it', (tester) async {
      onlyUpdates();
      await open(tester);
      expect(find.text('Nothing needs you right now.'), findsOne);
      expect(find.text('“Prices to Lisbon” failed'), findsOne);
      expect(find.text('All 214 files are there.'), findsOne);
      await tester.tap(find.text('Check the backup'));
      await tester.rest();
      expect(app().navigator.place.trails[Destination.inbox], hasLength(1));
    });

    testWidgets('a machine that signed the user out leads to the sign-in', (
      tester,
    ) async {
      onlyUpdates();
      app().studio.link.value = const LinkBlocked(
        Trouble(TroubleKind.signedOut),
      );
      await open(tester);
      await tester.tap(find.text('Studio Mac has signed you out'));
      await tester.rest();
      expect(app().navigator.place.covers, [const SignInAgainCover('studio')]);
    });

    testWidgets('can be cleared, and brought back', (tester) async {
      onlyUpdates();
      await open(tester);
      await tester.tap(find.text('Clear'));
      await tester.rest();
      expect(find.text('Check the backup'), findsNothing);
      expect(find.text('Nothing needs you'), findsOne);
      await tester.tap(find.text('Undo'));
      await tester.rest();
      expect(find.text('Check the backup'), findsOne);
    });

    testWidgets('one alone can be cleared from its menu', (tester) async {
      onlyUpdates();
      await open(tester);
      await tester.longPress(find.text('Check the backup'));
      await tester.rest();
      await tester.tap(find.text('Dismiss'));
      await tester.rest();
      expect(find.text('Check the backup'), findsNothing);
      expect(find.text('Morning briefing'), findsOne);
      await tester.pump(const Duration(seconds: 10));
      await tester.rest();
    });

    testWidgets('new ones are marked until the user has been elsewhere', (
      tester,
    ) async {
      onlyUpdates();
      app().preferences.text('inbox_seen').value = '[]';
      final semantics = tester.ensureSemantics();
      await open(tester);
      expect(find.bySemanticsLabel(RegExp('New')), findsWidgets);
      app().navigator.select(Destination.chats);
      await tester.rest();
      app().navigator.select(Destination.inbox);
      await tester.rest();
      expect(find.bySemanticsLabel(RegExp(r'\bNew\b(?! chat)')), findsNothing);
      semantics.dispose();
    });

    testWidgets('a result nobody has read is marked until it is', (
      tester,
    ) async {
      onlyUpdates();
      final semantics = tester.ensureSemantics();
      final studio = app().studio.routines!;
      studio.all.value = [
        Routine(
          machineId: 'studio',
          agentId: 'default',
          id: 'backup',
          name: 'Check the backup',
          timing: const RunByHand(),
          lastRunAt: app().now,
          lastResult: RoutineResult.ok,
          unreadCount: 1,
        ),
      ];
      await open(tester);
      final row = find.bySemanticsLabel(RegExp('New.*backup|backup.*New'));
      expect(row, findsOne);
      await tester.longPress(find.text('Check the backup'));
      await tester.rest();
      await tester.tap(find.text('Dismiss'));
      await tester.rest();
      // Read here, it is not news on other devices.
      expect(studio.all.value.single.unreadCount, 0);
      await tester.pump(const Duration(seconds: 10));
      await tester.rest();
      semantics.dispose();
    });

    testWidgets('one machine that cannot be reached does not stop the others', (
      tester,
    ) async {
      onlyUpdates();
      await open(tester);
      app().studio.routines!.nextTrouble = const Trouble(
        TroubleKind.unreachable,
      );
      await tester.fling(
        find.text('Nothing needs you right now.'),
        const Offset(0, 400),
        1000,
      );
      await tester.rest();
      expect(tester.takeException(), isNull);
      expect(find.text('Morning briefing'), findsOne);
      await tester.pump(const Duration(seconds: 12));
      await tester.rest();
    });
  });

  testWidgets('is quiet when there is nothing at all', (tester) async {
    made = TestApp();
    await app().pump(tester, at: _inbox);
    expect(find.text('Nothing needs you'), findsOne);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  for (final isAndroid in [true, false]) {
    testWidgets('can be used by everybody, Android: $isAndroid', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      made = TestApp(isAndroid: isAndroid)..fillWithSamples();
      await app().pump(
        tester,
        at: _inbox,
        settle: false,
        look: isAndroid ? AppLooks.material : AppLooks.glass,
      );
      await tester.rest();
      await expectLater(
        tester,
        meetsGuideline(
          isAndroid ? androidTapTargetGuideline : iOSTapTargetGuideline,
        ),
      );
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      semantics.dispose();
    });
  }
}

/// High enough for everything.
const _tall = FcLook(DesignLanguage.material, size: Size(412, 2400));

extension on WidgetTester {
  /// Orbs breathe while an agent works, so the screen never settles.
  Future<void> rest() async {
    for (var i = 0; i < 12; i++) {
      await pump(const Duration(milliseconds: 100));
    }
  }
}
