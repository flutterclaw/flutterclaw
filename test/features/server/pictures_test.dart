import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/outside.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../../support/app_harness.dart';
import '../this_phone/worlds.dart';

const _connect = Place(destination: Destination.server);

const _server = Place(
  destination: Destination.server,
  trails: {
    Destination.server: [ThisPhoneSpot()],
  },
);

const _some = [
  AppLooks.glass,
  AppLooks.glassDark,
  AppLooks.material,
  AppLooks.materialDark,
  AppLooks.materialLargeText,
];

/// Reads from right to left, as in Arabic.
const _rtl = FcLook(
  DesignLanguage.material,
  size: Size(412, 915),
  direction: TextDirection.rtl,
  padding: EdgeInsets.only(top: 48, bottom: 24),
);

void main() {
  void picture(
    String name,
    List<FcLook> looks,
    Place at, {
    void Function(TestApp app)? prepare,
    Future<void> Function(WidgetTester tester)? then,
  }) {
    for (final look in looks) {
      testWidgets('$name, ${look.name}', (tester) async {
        final app = TestApp(isAndroid: !look.language.isApple)
          ..fillWithSamples();
        app.thisPhone.connections.status.value = statusWith(
          app,
          networks: [wifi],
        );
        if (app.facts.isAndroid) {
          app.outside.service = ServiceRun(
            since: app.now.subtract(const Duration(days: 4, hours: 6)),
            start: ServiceStart.phoneOn,
          );
        } else {
          app.outside.isFree = null;
        }
        prepare?.call(app);
        await app.pump(tester, at: at, look: look, picture: true);
        await then?.call(tester);
        expect(tester.takeException(), isNull);
        final size = look == AppLooks.smallest ? 'smallest' : look.name;
        await tester.shoot('server/$name $size');
      });
    }
  }

  Future<void> down(WidgetTester tester, double by) async {
    await tester.drag(find.byType(Scrollable).first, Offset(0, -by));
    await tester.pumpAndSettle();
  }

  void noMessengers(TestApp app) {
    app.thisPhone.channels.all.value = FakeThisPhone().channels.all.value;
    app.outside.isFree = app.facts.isAndroid ? true : null;
  }

  picture('connect', [...AppLooks.all, _rtl], _connect);
  picture(
    'connect first',
    [..._some, AppLooks.glassLargeText, AppLooks.smallest, AppLooks.iPad, _rtl],
    _connect,
    prepare: (app) {
      noMessengers(app);
      app.thisPhone.mail.all.value = const [];
      app.thisPhone.services.all.value = const [];
    },
  );
  picture(
    'connect first below',
    const [AppLooks.glass, AppLooks.materialLargeText, AppLooks.smallest],
    _connect,
    prepare: noMessengers,
    then: (tester) => down(tester, 4000),
  );
  picture('page', [...AppLooks.all, _rtl], _server);
  picture(
    'page below',
    [..._some, _rtl],
    _server,
    then: (tester) => down(tester, 640),
  );
  picture('page end', _some, _server, then: (tester) => down(tester, 4000));
  picture(
    'connect held back',
    _some,
    _connect,
    prepare: (app) {
      noMessengers(app);
      app.outside.isFree = app.facts.isAndroid ? false : null;
      app.serverWatch.isServed.value = !app.facts.isAndroid;
    },
  );
  // WhatsApp comes first, whether it works or not.
  void allFive(TestApp app, {ChannelFault? whatsApp}) =>
      app.thisPhone.channels.all.value = [
        for (final (id, name) in const [
          ('discord', 'Discord'),
          ('signal', 'Signal'),
          ('slack', 'Slack'),
          ('telegram', 'Telegram'),
          ('whatsapp', 'WhatsApp'),
        ])
          ChannelView(
            id: id,
            name: name,
            isConfigured: true,
            isEnabled: true,
            state: id == 'whatsapp' && whatsApp != null
                ? 'needs_attention'
                : 'connected',
            fault: id == 'whatsapp' ? whatsApp : null,
            lastActivityAt: app.now.subtract(const Duration(minutes: 7)),
          ),
      ];
  void inOrder(WidgetTester tester) {
    double top(String name) => tester
        .getTopLeft(find.widgetWithText(FcRow, name, skipOffstage: false).last)
        .dy;
    final tops = [
      for (final name in const [
        'WhatsApp',
        'Telegram',
        'Signal',
        'Discord',
        'Slack',
      ])
        top(name),
    ];
    expect(tops, [...tops]..sort());
  }

  picture(
    'five messengers',
    const [AppLooks.glass, AppLooks.materialDark],
    _connect,
    prepare: allFive,
    then: (tester) async {
      inOrder(tester);
    },
  );
  picture(
    'link ended',
    const [AppLooks.glass, AppLooks.material, AppLooks.materialLargeText],
    _connect,
    prepare: (app) => allFive(app, whatsApp: ChannelFault.linkEnded),
  );
  picture(
    'stopped',
    const [
      AppLooks.material,
      AppLooks.materialDark,
      AppLooks.materialLargeText,
    ],
    _server,
    prepare: (app) {
      app.serverWatch.isServed.value = false;
      app.outside.service = null;
    },
  );
  picture(
    'off',
    const [AppLooks.material],
    _server,
    prepare: (app) {
      app.thisPhone.settings['energy.mode'] = 'open';
      app.serverWatch.isServed.value = false;
      app.outside.service = null;
    },
  );
  picture(
    'test',
    _some,
    const Place(
      destination: Destination.server,
      trails: {
        Destination.server: [ServerTestSpot()],
      },
    ),
    prepare: (app) {
      app.serverWatch.lastPulseAt = app.now.subtract(
        const Duration(minutes: 8),
      );
      app.outside.isFree = app.facts.isAndroid ? false : null;
    },
  );
  const mode = Place(covers: [ServerModeCover()]);
  picture(
    'mode five messengers',
    const [AppLooks.glass],
    mode,
    prepare: (app) => allFive(app, whatsApp: ChannelFault.linkEnded),
  );
  picture('mode', const [
    AppLooks.glass,
    AppLooks.glassLargeText,
    AppLooks.materialDark,
    AppLooks.iPad,
    _rtl,
  ], mode);
  picture(
    'mode unplugged',
    const [AppLooks.glass, AppLooks.material, AppLooks.smallest],
    mode,
    prepare: (app) => app.serverWatch.now(
      isCharging: false,
      isOnline: false,
      isHot: true,
      battery: 54,
    ),
  );
  picture(
    'mode setup',
    const [AppLooks.glass, AppLooks.materialDark],
    mode,
    then: (tester) async {
      final button = find.text(shownWords.serverModeSetup);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    },
  );
  picture(
    'advice',
    const [AppLooks.glass, AppLooks.materialDark],
    _server,
    then: (tester) async {
      await down(tester, 4000);
      final row = find.text(shownWords.serverAdvice);
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
    },
  );
  picture(
    'code',
    const [AppLooks.glass, AppLooks.materialDark],
    _server,
    then: (tester) async {
      final row = find.text(shownWords.serverAddress);
      await tester.scrollUntilVisible(
        row,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await Scrollable.ensureVisible(tester.element(row), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
    },
  );
}
