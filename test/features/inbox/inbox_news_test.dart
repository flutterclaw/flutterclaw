import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/app_harness.dart';
import 'outside_samples.dart';

/// What happens while somebody looks at the inbox, and while nobody does.
void main() {
  // Made inside of each test: what is made in setUp lives outside of its time,
  // and its streams would never arrive.
  TestApp? made;
  TestApp app() => made ??= _quiet();
  setUp(() => made = null);

  Future<void> open(
    WidgetTester tester, {
    FcLook look = _tall,
    Place at = _inbox,
  }) async {
    await app().pump(tester, at: at, look: look, settle: false);
    await tester.rest();
  }

  ApprovalAsk ask(String id, {DateTime? expiresAt}) => ApprovalAsk(
    id: id,
    // A chat this phone knows nothing about yet.
    chat: ChatRef(machineId: 'phone', agentId: 'default', chatId: 'of $id'),
    askedAt: app().now.subtract(const Duration(minutes: 1)),
    expiresAt: expiresAt,
    subject: ApprovalSubject.command,
    toolName: 'terminal',
    action: 'git push',
    choices: const [ApprovalChoice.once, ApprovalChoice.deny],
  );

  bool hasOpenedChat() =>
      app().machine.allChats.any((chat) => chat.ref.chatId.startsWith('of '));

  group('a request that is gone', () {
    testWidgets('costs nothing when it was answered here', (tester) async {
      app().machine.asks.value = [ask('one')];
      await open(tester);
      await tester.tap(find.text('Allow once'));
      app().machine.asks.value = const [];
      await tester.rest();
      expect(hasOpenedChat(), isFalse);
    });

    testWidgets('is looked up when it was answered elsewhere', (tester) async {
      app().machine.asks.value = [ask('one')];
      await open(tester);
      app().machine.asks.value = const [];
      await tester.rest();
      expect(hasOpenedChat(), isTrue);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('is not looked up while nobody looks', (tester) async {
      app().machine.asks.value = [ask('one'), ask('two')];
      await open(tester);
      app().navigator.select(Destination.chats);
      await tester.rest();
      app().machine.asks.value = [ask('two')];
      await tester.rest();
      app().navigator.select(Destination.inbox);
      await tester.rest();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      app().machine.asks.value = const [];
      await tester.rest();
      expect(hasOpenedChat(), isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.rest();
    });

    testWidgets('because its time was up needs no question', (tester) async {
      app().machine.asks.value = [
        ask('one', expiresAt: app().now.add(const Duration(minutes: 1))),
      ];
      await open(tester);
      app().now = app().now.add(const Duration(minutes: 1));
      app().machine.asks.value = const [];
      await tester.rest();
      expect(find.textContaining('Nobody answered in time'), findsOne);
      expect(hasOpenedChat(), isFalse);
      await tester.pump(const Duration(seconds: 12));
      await tester.rest();
    });

    testWidgets('while an app from outside waits is said too', (tester) async {
      app().thisPhone.connections.pairings.value = [pairingSample()];
      await open(tester);
      app().thisPhone.connections.pairings.value = const [];
      await tester.rest();
      expect(find.textContaining('It has already been answered'), findsOne);
      await tester.pump(const Duration(seconds: 12));
      await tester.rest();
    });

    testWidgets('at the moment of the answer says so once', (tester) async {
      app().thisPhone.connections.pairings.value = [pairingSample()];
      await open(tester);
      app().thisPhone.nextTrouble = const Trouble(TroubleKind.notFound);
      await tester.tap(find.text('Allow'));
      app().thisPhone.connections.pairings.value = const [];
      await tester.rest();
      expect(find.textContaining('It has already been answered'), findsOne);
      await tester.pump(const Duration(seconds: 12));
      await tester.rest();
      expect(find.textContaining('It has already been answered'), findsNothing);
    });
  });

  group('screen readers', () {
    testWidgets('VoiceOver reads what comes, not what was there', (
      tester,
    ) async {
      made = _quiet(isAndroid: false);
      app().machine.asks.value = [ask('one')];
      await open(tester, look: AppLooks.glass);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(supportsAnnounce: true);
      await tester.rest();
      List<String> heard() => [
        for (final said in tester.takeAnnouncements()) said.message,
      ];
      expect(heard(), isEmpty);
      app().machine.asks.value = [ask('one'), ask('two')];
      await tester.rest();
      expect(heard(), ['Molty wants to run a command']);
      // Away and back: nothing came while the user was here.
      app().navigator.select(Destination.chats);
      await tester.rest();
      app().machine.asks.value = [ask('one'), ask('two'), ask('three')];
      app().navigator.select(Destination.inbox);
      await tester.rest();
      expect(heard(), isEmpty);
    });

    testWidgets('VoiceOver hears which card opens after an answer', (
      tester,
    ) async {
      made = _quiet(isAndroid: false);
      app().machine.asks.value = [ask('one'), ask('two')];
      await open(tester, look: AppLooks.glass);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(supportsAnnounce: true);
      await tester.rest();
      await tester.ensureVisible(find.text('Allow once'));
      await tester.tap(find.text('Allow once'));
      await tester.rest();
      expect(
        [for (final said in tester.takeAnnouncements()) said.message],
        ['Molty wants to run a command'],
      );
    });

    testWidgets('TalkBack reads how many wait when that changes', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      app().machine.asks.value = [ask('one')];
      await open(tester);
      final header = find.bySemanticsLabel('1 needs you');
      expect(tester.getSemantics(header), isSemantics(isLiveRegion: false));
      app().machine.asks.value = [ask('one'), ask('two')];
      await tester.rest();
      expect(
        tester.getSemantics(find.bySemanticsLabel('2 need you')),
        isSemantics(isLiveRegion: true, isHeader: true),
      );
      semantics.dispose();
    });
  });

  group('updates', () {
    testWidgets('are not followed while nobody looks', (tester) async {
      await open(tester);
      app().navigator.select(Destination.chats);
      await tester.pumpAndSettle();
      final routines = app().machine.routines!;
      routines.all.value = [
        for (final routine in routines.all.value)
          Routine(
            machineId: routine.machineId,
            agentId: routine.agentId,
            id: routine.id,
            name: 'Renamed',
            timing: routine.timing,
            lastRunAt: app().now,
            lastResult: RoutineResult.ok,
          ),
      ];
      await tester.pump(Duration.zero);
      expect(tester.binding.hasScheduledFrame, isFalse);
      app().navigator.select(Destination.inbox);
      await tester.rest();
      expect(find.text('Renamed'), findsWidgets);
    });

    testWidgets('say that a machine cannot be asked', (tester) async {
      app().studio.link.value = LinkWaiting(
        retryAt: app().now.add(const Duration(minutes: 5)),
        trouble: const Trouble(TroubleKind.unreachable),
      );
      await open(tester);
      await tester.pump(const Duration(seconds: 11));
      await tester.rest();
      expect(find.text('Studio Mac isn’t answering.'), findsOne);
    });

    testWidgets('get the words of a routine when the machine is back', (
      tester,
    ) async {
      app().studio.link.value = const LinkResting();
      app().studio.routines!.history['tests'] = [
        RoutineRun(
          id: 'run',
          result: RoutineResult.ok,
          startedAt: app().now,
          summary: '**All 12** tests passed.\n',
        ),
      ];
      app().studio.routines!.all.value = [
        Routine(
          machineId: 'studio',
          agentId: 'rune',
          id: 'tests',
          name: 'Run the tests',
          timing: const RunEvery(Duration(hours: 1)),
          lastRunAt: app().now,
          lastResult: RoutineResult.ok,
        ),
      ];
      await open(tester);
      expect(find.text('All 12 tests passed.'), findsNothing);
      app().studio.link.value = const LinkUp();
      await tester.rest();
      expect(find.text('All 12 tests passed.'), findsOne);
    });

    testWidgets('that cannot be loaded are not passed over in silence', (
      tester,
    ) async {
      await open(tester);
      app().studio.routines!.nextTrouble = const Trouble(TroubleKind.timeout);
      await tester.fling(
        find.text('Nothing needs you right now.'),
        const Offset(0, 400),
        1000,
      );
      await tester.rest();
      expect(find.text('That took too long.'), findsOne);
      await tester.pump(const Duration(seconds: 12));
      await tester.rest();
    });

    testWidgets('an account without credit leads to it', (tester) async {
      final account = app().thisPhone.accounts.all.value.firstWhere(
        (account) => account.isConfigured,
      );
      app().thisPhone.accounts.all.value = [refused(account)];
      await open(tester);
      await tester.tap(find.text('${account.name} no longer accepts your key'));
      await tester.rest();
      expect(app().navigator.place.covers, [
        SettingsCover([AccountSpot(account.id)]),
      ]);
    });

    testWidgets('a machine that does not take what is lent', (tester) async {
      final info = app().studio.info.value;
      app().studio.info.value = MachineInfo(
        name: info.name,
        abilities: info.abilities,
        warning: const Trouble(TroubleKind.waitingForApproval),
      );
      await open(tester);
      await tester.tap(find.text('Studio Mac can’t use this phone yet'));
      await tester.rest();
      expect(app().navigator.place.covers, [
        const SettingsCover([MachineSpot('studio')]),
      ]);
    });
  });

  testWidgets('"Now" does not stay for ever', (tester) async {
    app().machine.asks.value = [
      ask('one'),
      ApprovalAsk(
        id: 'two',
        chat: const ChatRef(
          machineId: 'phone',
          agentId: 'default',
          chatId: 'of two',
        ),
        askedAt: app().now,
        subject: ApprovalSubject.command,
        toolName: 'terminal',
        action: 'ls',
        choices: const [ApprovalChoice.once, ApprovalChoice.deny],
      ),
    ];
    await open(tester);
    expect(find.textContaining('Now'), findsOne);
    app().now = app().now.add(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1, seconds: 1));
    await tester.rest();
    expect(find.textContaining('Now'), findsNothing);
  });
}

const _inbox = Place(destination: Destination.inbox);

/// High enough for everything.
const _tall = FcLook(DesignLanguage.material, size: Size(412, 2400));

/// The samples without requests, and nobody at work.
TestApp _quiet({bool isAndroid = true}) {
  final app = TestApp(isAndroid: isAndroid)..fillWithSamples();
  app.thisPhone.connections.signIns.value = const [];
  app.thisPhone.channels.requests.value = const [];
  for (final machine in app.fleet.machines.value) {
    machine.asks.value = const [];
    for (final chat in machine.allChats) {
      chat.update(isRunning: false);
    }
  }
  return app;
}

extension on WidgetTester {
  /// Orbs breathe while an agent works, so the screen never settles.
  Future<void> rest() async {
    for (var i = 0; i < 12; i++) {
      await pump(const Duration(milliseconds: 100));
    }
  }
}
