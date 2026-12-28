import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/linux_home.dart';
import 'package:flutterclaw/features/this_phone/connections_page.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../../support/app_harness.dart';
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
    List<Spot> trail, {
    void Function(TestApp app)? prepare,
    Future<void> Function(WidgetTester tester, TestApp app)? then,
  }) {
    for (final look in looks) {
      testWidgets('$name, ${look.name}', (tester) async {
        final app = TestApp(isAndroid: !look.language.isApple)
          ..fillWithSamples();
        app.thisPhone.connections.status.value = statusWith(
          app,
          networks: [wifi],
        );
        prepare?.call(app);
        await app.pump(
          tester,
          at: Place(covers: [SettingsCover(trail)]),
          look: look,
          picture: true,
        );
        await then?.call(tester, app);
        expect(tester.takeException(), isNull);
        await tester.shoot('this_phone/$name ${look.name}');
      });
    }
  }

  Future<void> Function(WidgetTester, TestApp) guide(
    String title, [
    Future<void> Function(WidgetTester tester)? then,
  ]) => (tester, app) async {
    await openGuide(tester, title);
    await then?.call(tester);
  };

  void empty(TestApp app) => app.thisPhone.energy.value = const PhoneEnergy(
    EnergyLevel.paused,
    EnergyReason.emptyBattery,
  );
  picture(
    'saving',
    const [AppLooks.glass, AppLooks.materialDark, AppLooks.materialLargeText],
    const [ThisPhoneSpot()],
    prepare: empty,
  );

  picture('phone', AppLooks.all, const [ThisPhoneSpot()]);
  picture('phone moving in', _small, const [
    ThisPhoneSpot(),
  ], prepare: (app) => app.thisPhone.state.value = const PhoneMovingIn(0.42));
  picture(
    'phone broken',
    _small,
    const [ThisPhoneSpot()],
    prepare: (app) => app.thisPhone.state.value = const PhoneBroken(
      'database disk image is malformed',
    ),
  );
  picture('connections', AppLooks.all, const [ConnectionsSpot()]);
  picture(
    'connections address',
    [..._small, AppLooks.glassDark, AppLooks.material, AppLooks.iPad],
    const [ConnectionsSpot()],
    prepare: (app) {
      app.thisPhone.connections.signIns.value = const [];
      joinVpn(app);
    },
  );
  picture('helper', AppLooks.all, const [
    ConnectionsSpot(),
    HelperSpot('tab-1'),
  ], prepare: (app) => app.thisPhone.connections.helpers.value = [helper]);
  picture(
    'connections below',
    [..._small, AppLooks.tablet],
    const [ConnectionsSpot()],
    then: (tester, app) async {
      await tester.scrollUntilVisible(
        find.text(shownWords.phoneProgram),
        400,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
    },
  );
  picture(
    'connections closed',
    [..._small, AppLooks.material],
    const [ConnectionsSpot()],
    prepare: (app) => app.thisPhone.connections
      ..status.value = const GatewayStatus(reach: GatewayReach.loopback)
      ..clients.value = const []
      ..signIns.value = const [],
  );
  picture(
    'connections port',
    _small,
    const [ConnectionsSpot()],
    prepare: (app) {
      app.thisPhone.connections.signIns.value = const [];
      blockPort(app);
    },
  );
  picture('connection', AppLooks.all, const [
    ConnectionsSpot(),
    ConnectionSpot('client-2'),
  ]);
  picture('connection agent', _small, const [
    ConnectionsSpot(),
    ConnectionSpot('client-3'),
  ]);
  picture(
    'guide desktop',
    [..._small, AppLooks.iPad],
    const [ConnectionsSpot()],
    then: guide(shownWords.phoneDesktop),
  );
  picture(
    'guide terminal',
    _small,
    const [ConnectionsSpot()],
    then: guide(shownWords.phoneTerminal, (tester) async {
      final make = find.text(shownWords.phoneMakeCommand);
      await tester.ensureVisible(make);
      await tester.tap(make);
      await tester.pumpAndSettle();
    }),
  );
  picture(
    'guide openclaw',
    [..._small, AppLooks.glassDark],
    const [ConnectionsSpot()],
    then: guide(shownWords.phoneOpenClaw),
  );
  picture(
    'guide agent',
    _small,
    const [ConnectionsSpot()],
    prepare: openPeerPort,
    then: guide(shownWords.phoneAgent, (tester) async {
      await tester.enterText(find.byType(EditableText), 'Vera');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(shownWords.phoneMakeKey));
      await tester.tap(find.text(shownWords.phoneMakeKey));
      await tester.pumpAndSettle();
    }),
  );
  picture('guide program', _small, const [
    ConnectionsSpot(),
  ], then: guide(shownWords.phoneProgram));
  picture(
    'guide closed',
    _small,
    const [ConnectionsSpot()],
    prepare: (app) => app.thisPhone.connections.status.value =
        const GatewayStatus(reach: GatewayReach.loopback),
    then: guide(shownWords.phoneDesktop),
  );
  picture('linux', AppLooks.all, const [LinuxSpot()]);
  picture('linux installing', _small, const [
    LinuxSpot(),
  ], prepare: (app) => app.linux.state.value = const LinuxInstalling(0.62));
  picture(
    'linux ready',
    _small,
    const [LinuxSpot()],
    prepare: (app) => app.linux.state.value = const LinuxReady(
      version: 'Alpine 3.25',
      bytes: 212000000,
    ),
  );
  picture(
    'linux remove',
    const [AppLooks.materialDark, AppLooks.materialLargeText],
    const [LinuxSpot()],
    prepare: (app) => app.linux.state.value = const LinuxReady(
      version: 'Alpine 3.25',
      bytes: 212000000,
    ),
    then: (tester, app) async {
      final remove = find.text(shownWords.phoneLinuxRemove);
      await tester.scrollUntilVisible(remove, 200);
      await tapOn(tester, remove);
    },
  );
  picture(
    'linux broken',
    _small,
    const [LinuxSpot()],
    prepare: (app) =>
        app.linux.state.value = const LinuxBroken('proot: execve failed'),
  );
  picture(
    'linux not here',
    [AppLooks.glass, AppLooks.glassDark, AppLooks.glassLargeText],
    const [LinuxSpot()],
    prepare: (app) => app.linux.state.value = const LinuxUnsupported(),
  );

  for (final look in [AppLooks.glass, AppLooks.smallest]) {
    testWidgets('mirrored, ${look.name}', (tester) async {
      final app = TestApp(isAndroid: !look.language.isApple)..fillWithSamples();
      app.thisPhone.connections
        ..signIns.value = const []
        ..status.value = statusWith(app, networks: [wifi, vpn]);
      await app.pump(
        tester,
        home: const Directionality(
          textDirection: TextDirection.rtl,
          child: ConnectionsPage(),
        ),
        look: look,
        picture: true,
      );
      expect(tester.takeException(), isNull);
      await tester.shoot('this_phone/mirrored ${look.name}');
    });
  }
}
