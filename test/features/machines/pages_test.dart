import 'package:fc_design/fc_design.dart' show DesignLanguage, FcPage;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderScope;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/app_services.dart';
import 'package:flutterclaw/features/machines/machine_page.dart';
import 'package:flutterclaw/features/machines/machines_page.dart';
import 'package:flutterclaw/features/machines/notify.dart';

import '../../support/app_harness.dart';
import 'worlds.dart';

void main() {
  late TestApp app;

  setUp(() => app = TestApp()..fillWithSamples());

  const add = Place(covers: [AddMachineCover()]);
  const studio = Place(
    covers: [
      SettingsCover([MachinesSpot(), MachineSpot('studio')]),
    ],
  );

  group('a machine', () {
    testWidgets('that is down is examined, with one remedy', (tester) async {
      app.studio.link.value = LinkWaiting(
        trouble: const Trouble(TroubleKind.refused),
        retryAt: app.now,
      );
      app.fleet.checkups = [brokenCheckup];
      await app.pump(tester, at: studio);
      await tapOn(tester, find.text('Fix connection'));
      expect(find.text('Hermes is running'), findsOneWidget);
      expect(find.text('hermes webapp --no-open'), findsOneWidget);
      expect(find.text('What was found'), findsOneWidget);
      // Steps that were not made are not shown as if they were.
      expect(find.text('The versions fit together'), findsNothing);
    });

    testWidgets('that is signed out leads to the door', (tester) async {
      app.studio.link.value = signedOut;
      await app.pump(tester, at: studio);
      await tapOn(tester, find.text('Sign in'));
      expect(app.navigator.place.covers.last, isA<SignInAgainCover>());
    });

    testWidgets('comes back while it is looked at', (tester) async {
      app.studio.link.value = signedOut;
      await app.pump(tester, at: studio);
      app.studio.link.value = const LinkUp();
      await tester.pumpAndSettle();
      expect(find.text('Connected'), findsOneWidget);
      expect(find.text('Sign in'), findsNothing);
    });

    testWidgets('has its name in the bar once the page shows it no more', (
      tester,
    ) async {
      await app.pump(tester, at: studio, look: AppLooks.smallest);
      final page = find.descendant(
        of: find.byType(MachinePage),
        matching: find.byType(FcPage),
      );
      expect(tester.widget<FcPage>(page).title, isEmpty);
      await tester.drag(page, const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(tester.widget<FcPage>(page).title, 'Studio Mac');
    });

    testWidgets('is removed after it was said what is lost', (tester) async {
      await app.pump(tester, at: studio);
      await tapOn(tester, find.text('Remove machine'));
      expect(find.textContaining('unsent messages'), findsOneWidget);
      await tapOn(tester, find.text('Cancel'));
      expect(app.fleet.calls, isEmpty);
      await tapOn(tester, find.text('Remove machine'));
      await tapOn(tester, find.text('Remove'));
      expect(app.fleet.calls, ['remove studio']);
      expect(find.text('Home server'), findsOneWidget);
      expect(find.text('Studio Mac'), findsNothing);
    });

    for (final (name, home, isLeft) in [
      ('its page', const MachinePage(machineId: 'studio'), true),
      ('the list', const MachinesPage(), false),
    ]) {
      testWidgets('says from $name that it is gone, however long it takes', (
        tester,
      ) async {
        final fleet = SlowFleet(app.fleet);
        await app.pump(
          tester,
          home: ProviderScope(
            overrides: [fleetProvider.overrideWithValue(fleet)],
            child: home,
          ),
        );
        if (isLeft) {
          await tapOn(tester, find.text('Remove machine'));
        } else {
          await tester.longPress(find.text('Studio Mac'));
          await tester.pumpAndSettle();
          await tapOn(tester, find.text('Remove'));
        }
        await tapOn(tester, find.text('Remove').last);
        expect(app.fleet.calls, ['remove studio']);
        expect(find.text('Studio Mac was removed'), findsNothing);
        fleet.farewell.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Studio Mac was removed'), findsOneWidget);
      });
    }

    testWidgets('says why it is not used, not only that it is silent', (
      tester,
    ) async {
      app.studio.link.value = const LinkBlocked(
        Trouble(TroubleKind.machineTooOld),
      );
      await app.pump(tester, at: studio);
      expect(find.textContaining('too old'), findsOneWidget);
      expect(find.text('hermes update'), findsOneWidget);
      expect(find.textContaining('isn’t answering'), findsNothing);

      app.studio.link.value = LinkWaiting(
        trouble: const Trouble(TroubleKind.certificate),
        retryAt: app.now,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('certificate'), findsOneWidget);
      // Not that it is silent, or that the phone has no network.
      expect(find.textContaining('isn’t answering'), findsNothing);
      expect(find.textContaining('no network'), findsNothing);
      // Trying again does not make the page jump.
      app.studio.link.value = const LinkConnecting(
        last: Trouble(TroubleKind.certificate),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('certificate'), findsOneWidget);
      // One that is only silent is called so.
      app.studio.link.value = LinkWaiting(
        trouble: const Trouble(TroubleKind.unreachable),
        retryAt: app.now,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('isn’t answering'), findsOneWidget);
    });

    testWidgets('asks only once to sign in', (tester) async {
      app.studio.link.value = signedOut;
      app.fleet.checkups = const [
        Checkup(
          steps: {CheckStep.signIn: CheckResult.failed},
          problem: Trouble(TroubleKind.signedOut),
          isDone: true,
        ),
      ];
      await app.pump(tester, at: studio);
      await tapOn(tester, find.byTooltip('More').last);
      await tapOn(tester, find.text('Fix connection'));
      expect(find.text('Sign in'), findsOneWidget);
    });

    testWidgets('that was removed elsewhere says so', (tester) async {
      await app.pump(tester, at: studio);
      await app.fleet.remove('studio');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Vera'), findsNothing);
    });

    testWidgets('that answers elsewhere keeps its chats', (tester) async {
      app.studio.link.value = LinkWaiting(
        trouble: const Trouble(TroubleKind.refused),
        retryAt: app.now,
      );
      app.fleet
        ..checkups = const [
          Checkup(
            steps: {CheckStep.address: CheckResult.failed},
            problem: Trouble(
              TroubleKind.wrongPort,
              suggestion: 'http://studio.local:9120',
            ),
            isDone: true,
          ),
        ]
        ..places['http://studio.local:9120'] = const FoundMachine(
          kind: MachineKind.hermes,
          address: 'http://studio.local:9120',
          name: 'studio.local',
        )
        ..signInSteps = [SignInDone(app.studio)];
      await app.pump(tester, at: studio);
      await tapOn(tester, find.text('Fix connection'));
      await tapOn(tester, find.textContaining('Use http'));
      await tester.pumpAndSettle();
      expect(app.fleet.calls, [
        'identify',
        'readdress studio http://studio.local:9120 none',
      ]);
      expect(find.text('The address was changed'), findsOneWidget);
      expect(app.navigator.place.covers, studio.covers);
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('shows where it is and lets one change that', (tester) async {
      await app.pump(tester, at: studio);
      await tapOn(tester, find.text(app.studio.info.value.address!));
      expect(find.text('Where is Studio Mac now?'), findsOneWidget);
      expect(app.navigator.place.covers.last, const MoveMachineCover('studio'));
    });

    testWidgets('may be quiet', (tester) async {
      await app.pump(tester, at: studio);
      expect(notifiesAbout(app.preferences, 'studio').value, isTrue);
      await tapOn(tester, find.text('Notify me'));
      expect(notifiesAbout(app.preferences, 'studio').value, isFalse);
      expect(notifiesAbout(app.preferences, 'server').value, isTrue);
    });
  });

  group('the list', () {
    const list = Place(
      covers: [
        SettingsCover([MachinesSpot()]),
      ],
    );

    testWidgets('has the order that the user wants', (tester) async {
      await app.pump(tester, at: list);
      final before = [for (final m in app.fleet.machines.value) m.id];
      await tester.longPress(find.text('Studio Mac'));
      await tester.pumpAndSettle();
      final up = find.text('Move up');
      final isLast = before.last == 'studio';
      await tapOn(tester, isLast ? up : find.text('Move down'));
      final after = [for (final m in app.fleet.machines.value) m.id];
      expect(after, isNot(before));
      expect(after.first, before.first);
      expect(after.toSet(), before.toSet());
    });

    testWidgets('shows what is wrong, and changes with the machines', (
      tester,
    ) async {
      await app.pump(tester, at: list);
      expect(find.textContaining('Connected · '), findsNWidgets(2));
      app.studio.link.value = signedOut;
      await tester.pumpAndSettle();
      expect(find.textContaining('Signed out'), findsOneWidget);
      app.fleet.add(newMachine());
      await tester.pumpAndSettle();
      expect(find.text('Laptop'), findsOneWidget);
    });

    testWidgets('gives large text the room it needs', (tester) async {
      await app.pump(
        tester,
        at: list,
        look: const FcLook(
          DesignLanguage.material,
          size: Size(320, 569),
          textScale: 3.1,
        ),
      );
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(find.text('Studio Mac'), 100);
      // Words are not broken into letters.
      expect(tester.getSize(find.text('Studio Mac')).width, greaterThan(100));
    });

    testWidgets('holds long and strange names, and many machines', (
      tester,
    ) async {
      await app.fleet.rename('studio', 'חדר עבודה ${'long ' * 30}');
      for (var i = 0; i < 200; i++) {
        app.fleet.add(FakeMachine(id: 'm$i', name: '🦀 Machine $i'));
      }
      await app.pump(tester, at: list, look: AppLooks.smallest);
      expect(tester.takeException(), isNull);
      expect(find.text('🦀 Machine 199'), findsNothing);
    });
  });

  for (final look in [AppLooks.glass, AppLooks.material]) {
    for (final (name, at) in [
      (
        'list',
        const Place(
          covers: [
            SettingsCover([MachinesSpot()]),
          ],
        ),
      ),
      ('machine', studio),
      ('add', add),
      ('again', const Place(covers: [SignInAgainCover('server')])),
    ]) {
      testWidgets('$name can be tapped and read, ${look.name}', (tester) async {
        final semantics = tester.ensureSemantics();
        await app.pump(tester, at: at, look: look);
        expect(tester.binding.hasScheduledFrame, isFalse);
        await expectLater(
          tester,
          meetsGuideline(
            look.language.isApple
                ? iOSTapTargetGuideline
                : androidTapTargetGuideline,
          ),
        );
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        semantics.dispose();
      });
    }
  }
}
