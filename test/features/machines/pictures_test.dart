import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/nearby_machines.dart';

import '../../support/app_harness.dart';
import '../this_phone/worlds.dart' show reveal;
import 'worlds.dart';

const _small = [
  AppLooks.glass,
  AppLooks.materialDark,
  AppLooks.materialLargeText,
];

void main() {
  void picture(
    String name,
    List<FcLook> looks,
    Place at, {
    void Function(TestApp app)? prepare,
    Future<void> Function(WidgetTester tester, TestApp app)? then,
  }) {
    for (final look in looks) {
      testWidgets('$name, ${look.name}', (tester) async {
        final app = TestApp(isAndroid: !look.language.isApple)
          ..fillWithSamples();
        prepare?.call(app);
        await app.pump(tester, at: at, look: look, picture: true);
        await then?.call(tester, app);
        expect(tester.takeException(), isNull);
        await tester.shoot('machines/$name ${look.name}');
      });
    }
  }

  const list = Place(
    covers: [
      SettingsCover([MachinesSpot()]),
    ],
  );
  const one = Place(
    covers: [
      SettingsCover([MachinesSpot(), MachineSpot('studio')]),
    ],
  );
  const add = Place(covers: [AddMachineCover()]);

  picture('list', AppLooks.all, list);
  picture(
    'list troubled',
    _small,
    list,
    prepare: (app) {
      app.studio.link.value = signedOut;
      app.server.link.value = LinkWaiting(
        trouble: const Trouble(TroubleKind.unreachable),
        retryAt: app.now,
      );
    },
  );
  for (final look in _small) {
    testWidgets('list alone, ${look.name}', (tester) async {
      final app = TestApp()..fillPhone();
      await app.pump(tester, at: list, look: look, picture: true);
      expect(tester.takeException(), isNull);
      await tester.shoot('machines/list alone ${look.name}');
    });
  }
  picture('machine', AppLooks.all, one);
  picture(
    'machine down',
    _small,
    one,
    prepare: (app) {
      app.studio.link.value = LinkWaiting(
        trouble: const Trouble(TroubleKind.refused),
        retryAt: app.now,
      );
      app.fleet.checkups = [brokenCheckup];
    },
    then: (tester, app) async {
      await tester.tap(find.text(shownWords.linkFix));
      await tester.pumpAndSettle();
    },
  );
  picture(
    'machine signed out',
    _small,
    one,
    prepare: (app) => app.studio.link.value = signedOut,
  );

  picture('add', AppLooks.all, add);
  picture(
    'add trouble',
    _small,
    const Place(covers: [AddMachineCover('studio.local:18789')]),
    prepare: (app) => app.fleet.places['studio.local:18789'] = const Trouble(
      TroubleKind.wrongPort,
      detail: 'HTTP 404 at /health',
      suggestion: 'http://studio.local:9120',
    ),
  );
  picture(
    'add found',
    [..._small, AppLooks.glassDark, AppLooks.material],
    const Place(covers: [AddMachineCover('laptop.local')]),
    prepare: (app) => app.fleet.places['laptop.local'] = laptop,
  );
  picture(
    'add key',
    _small,
    const Place(covers: [AddMachineCover('laptop.local')]),
    prepare: (app) => app.fleet.places['laptop.local'] = attic,
  );
  picture(
    'add approval',
    _small,
    const Place(covers: [AddMachineCover('laptop.local')]),
    prepare: (app) {
      app.fleet
        ..places['laptop.local'] = attic
        ..signInSteps = const [
          SignInWaitsForApproval(
            requestId: 'k3-91fa',
            command: 'openclaw devices approve k3-91fa',
          ),
        ];
    },
    then: (tester, app) async {
      // Far below the field when the text is large.
      await tester.drag(
        find.byType(CustomScrollView).last,
        const Offset(0, -500),
      );
      await tester.pumpAndSettle();
      await reveal(tester, find.text(shownWords.machinesByApproval));
      await tester.pumpAndSettle();
      await tester.tap(find.text(shownWords.machinesByApproval));
      await tester.pumpAndSettle();
      await reveal(tester, find.text(shownWords.machinesAskForAccess));
      await tester.tap(find.text(shownWords.machinesAskForAccess));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
    },
  );
  picture(
    'add done',
    [..._small, AppLooks.glassDark, AppLooks.material],
    const Place(covers: [AddMachineCover('laptop.local')]),
    prepare: (app) {
      app.fleet
        ..places['laptop.local'] = laptop
        ..signInSteps = [SignInDone(newMachine())];
    },
    then: (tester, app) async {
      await tester.tap(find.text(shownWords.machinesOpenBrowser));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
    },
  );
  picture(
    'scan',
    _small,
    add,
    then: (tester, app) async {
      await reveal(tester, find.text(shownWords.machinesScan));
      await tester.pumpAndSettle();
      await tester.tap(find.text(shownWords.machinesScan));
      await tester.pumpAndSettle();
    },
  );
  picture(
    'find',
    _small,
    add,
    then: (tester, app) async {
      await reveal(tester, find.text(shownWords.machinesFind));
      await tester.pumpAndSettle();
      await tester.tap(find.text(shownWords.machinesFind));
      await tester.pumpAndSettle();
    },
  );
  picture(
    'sign in again',
    _small,
    const Place(covers: [SignInAgainCover('server')]),
  );
  picture(
    'nearby',
    _small,
    add,
    prepare: (app) => app.nearby.found.value = const [
      NearbyMachine(name: 'Attic', address: 'http://192.168.1.40:18789'),
      NearbyMachine(name: 'Pixel 9', address: 'http://192.168.1.23:18789'),
    ],
  );
  picture('move', _small, const Place(covers: [MoveMachineCover('studio')]));
  picture(
    'move and prove',
    _small,
    const Place(covers: [MoveMachineCover('studio', 'laptop.local')]),
    prepare: (app) {
      app.fleet
        ..places['laptop.local'] = laptop
        ..signInSteps = const [SignInFailed(Trouble(TroubleKind.signInNeeded))];
    },
    then: (tester, app) async {
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
    },
  );
}
