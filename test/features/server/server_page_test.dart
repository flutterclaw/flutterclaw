import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/linux_home.dart';
import 'package:flutterclaw/app/services/outside.dart';
import 'package:flutterclaw/features/server/server_page.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../../support/app_harness.dart';
import '../this_phone/worlds.dart';

const _server = Place(destination: Destination.server);

void main() {
  late TestApp app;

  setUp(() => app = TestApp()..fillWithSamples());

  Future<void> show(WidgetTester tester) => app.pump(tester, at: _server);

  /// The page is long, and builds only what is near.
  Future<Finder> to(WidgetTester tester, String text) async {
    final found = find.text(text);
    await tester.scrollUntilVisible(
      found,
      200,
      scrollable: find
          .descendant(
            of: find.byType(ServerPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    return found.last;
  }

  FcSwitchRow switchOf(WidgetTester tester, String title) =>
      tester.widget(find.widgetWithText(FcSwitchRow, title));

  Future<void> turn(WidgetTester tester, String title, {required bool isOn}) {
    switchOf(tester, title).onChanged!(isOn);
    return tester.pumpAndSettle();
  }

  void comeBack(WidgetTester tester) => tester.binding
    ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
    ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);

  Object? mode() => app.thisPhone.settings['energy.mode'];

  testWidgets('one tap turns the server off, and on again', (tester) async {
    await show(tester);
    expect(switchOf(tester, 'Answer all the time').value, isTrue);
    await turn(tester, 'Answer all the time', isOn: false);
    expect(mode(), 'open');
    expect(find.text('Only while charging'), findsNothing);
    expect(find.textContaining('only while the app is open'), findsOneWidget);

    await turn(tester, 'Answer all the time', isOn: true);
    expect(mode(), 'always');
    await turn(tester, 'Only while charging', isOn: true);
    expect(mode(), 'charging');
    await turn(tester, 'Only while charging', isOn: false);
    expect(mode(), 'always');
  });

  group('stopped in its notification', () {
    testWidgets('is started again on the page', (tester) async {
      app.serverWatch.isServed.value = false;
      app.outside.service = null;
      await show(tester);
      expect(find.text('Not running'), findsOneWidget);
      await tester.tap(find.text('Start now'));
      await tester.pumpAndSettle();
      expect(app.serverWatch.isServed.value, isTrue);
      expect(find.text('Start now'), findsNothing);
      expect(find.text('Not running'), findsNothing);
      expect(mode(), 'always');
    });

    testWidgets('but not when it waits for the charger', (tester) async {
      app.thisPhone.settings['energy.mode'] = 'charging';
      app.serverWatch
        ..isServed.value = false
        ..now(isCharging: false);
      await show(tester);
      expect(find.text('Waits for the charger'), findsOneWidget);
      expect(find.text('Start now'), findsNothing);
      app.serverWatch.now(isCharging: true);
      await tester.pumpAndSettle();
      expect(find.text('Not running'), findsOneWidget);
      await tester.tap(find.text('Start now'));
      await tester.pumpAndSettle();
      expect(app.serverWatch.isServed.value, isTrue);
      expect(mode(), 'charging');
    });
  });

  group('nothing moves away under the finger', () {
    final row = find.text('Connect a messenger');

    setUp(() => app.outside.isFree = false);

    testWidgets('the rows come when the phone has answered', (tester) async {
      final answer = Completer<void>();
      app.outside.answer = answer.future;
      await app.pump(tester, at: _server, settle: false);
      await tester.pump(const Duration(milliseconds: 400));
      expect(row, findsNothing);
      answer.complete();
      await tester.pump();
      await tester.pump();
      final place = tester.getTopLeft(row);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(row), place);
      expect(find.text('Android slows this app down'), findsOneWidget);
    });

    testWidgets('and without its answer after a moment', (tester) async {
      app.outside.answer = Completer<void>().future;
      await app.pump(tester, at: _server, settle: false);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(row, findsOneWidget);
    });
  });

  testWidgets('says since when it runs and what started it', (tester) async {
    app.outside.service = ServiceRun(
      since: app.now.subtract(const Duration(days: 1)),
      start: ServiceStart.phoneOn,
    );
    await show(tester);
    expect(
      find.textContaining('The phone was turned on then.', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('opens the network, and who has access', (tester) async {
    app.thisPhone.connections.status.value = statusWith(
      app,
      networks: [wifi],
      reach: GatewayReach.loopback,
    );
    await show(tester);
    await to(tester, 'Who has access');
    final lan = find.byWidgetPredicate(
      (widget) => widget is FcSwitchRow && widget.title == shownWords.serverLan,
    );
    tester.widget<FcSwitchRow>(lan).onChanged!(true);
    await tester.pumpAndSettle();
    expect(app.thisPhone.connections.status.value.reach, GatewayReach.network);
    await tester.tap(await to(tester, 'Who has access'));
    await tester.pumpAndSettle();
    expect(app.navigator.place.trailOf(Destination.server), const [
      ConnectionsSpot(),
    ]);
  });

  testWidgets('its address is copied, and shown for a camera', (tester) async {
    app.thisPhone.connections.status.value = statusWith(app, networks: [wifi]);
    await show(tester);
    await tester.tap(await to(tester, 'Address'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(shownWords.phoneCodeLabel), findsOneWidget);
  });

  for (final (title, spot) in [
    ('Telegram', const ChannelSpot('telegram') as Spot),
    ('Connect a messenger', const ChannelsSpot()),
    ('Test the server', const ServerTestSpot()),
    ('Use other apps', const OtherAppsSpot()),
    ('What agents can use', const LendingSpot()),
    ('Services', const ServicesSpot()),
    ('Email', const EmailSpot()),
    ('Web search', const WebSearchSpot()),
    ('Linux', const LinuxSpot()),
  ]) {
    testWidgets('$title opens beside or above it', (tester) async {
      await show(tester);
      await tester.tap(await to(tester, title));
      await tester.pumpAndSettle();
      expect(app.navigator.place.trailOf(Destination.server), [spot]);
    });
  }

  testWidgets('is reached from the settings too', (tester) async {
    await app.pump(
      tester,
      at: const Place(
        covers: [
          SettingsCover([ThisPhoneSpot()]),
        ],
      ),
    );
    expect(find.text('Pixel 9'), findsOneWidget);
    expect(find.text('Answer all the time'), findsOneWidget);
  });

  group('needs the owner', () {
    testWidgets('when Android holds it back, until it does not', (
      tester,
    ) async {
      app.outside.isFree = false;
      await show(tester);
      await tester.tap(await to(tester, 'Android slows this app down'));
      expect(app.outside.calls, ['background']);

      app.outside.isFree = true;
      comeBack(tester);
      await tester.pumpAndSettle();
      expect(find.text('Android slows this app down'), findsNothing);
      await tester.tap(await to(tester, 'Battery use'));
      expect(app.outside.calls.last, 'system settings');
    });

    testWidgets('but not about the battery of a phone that is no server', (
      tester,
    ) async {
      app.outside.isFree = false;
      app.thisPhone.settings['energy.mode'] = 'open';
      await show(tester);
      expect(find.text('Android slows this app down'), findsNothing);
    });

    testWidgets('when WhatsApp ended the link, and leads to a new one', (
      tester,
    ) async {
      app.thisPhone.channels.put(
        const ChannelView(
          id: 'whatsapp',
          name: 'WhatsApp',
          isConfigured: true,
          isEnabled: true,
          state: 'needs_attention',
          fault: ChannelFault.linkEnded,
        ),
      );
      await show(tester);
      await tester.tap(
        await to(tester, shownWords.channelsFaultLinkEnded('WhatsApp')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(shownWords.channelsLinkAgain).first);
      await tester.pumpAndSettle();
      expect(find.text(shownWords.channelsWhatsappGetCode), findsOneWidget);
    });

    testWidgets('when a messenger does', (tester) async {
      app.thisPhone.channels.put(
        const ChannelView(
          id: 'signal',
          name: 'Signal',
          isConfigured: true,
          isEnabled: true,
          state: 'needs_attention',
        ),
      );
      await show(tester);
      await tester.tap(
        await to(tester, shownWords.serverMessengerProblem('Signal')),
      );
      await tester.pumpAndSettle();
      expect(app.navigator.place.trailOf(Destination.server), const [
        ChannelSpot('signal'),
      ]);
    });
  });

  testWidgets('a link of version 1 can be found here', (tester) async {
    app.thisPhone.channels.oldWhatsApp.value = '34600000000';
    await show(tester);
    await tester.tap(await to(tester, shownWords.inboxOldWhatsapp));
    await tester.pumpAndSettle();
    expect(app.navigator.place.trailOf(Destination.server), const [
      ChannelSpot('whatsapp'),
    ]);
  });

  testWidgets('its owner chooses how hard it tries', (tester) async {
    await show(tester);
    await tester.tap(await to(tester, shownWords.serverReliability));
    await tester.pumpAndSettle();
    // What happens without a choice.
    expect(find.text(shownWords.settingsSetReliabilityAuto), findsOneWidget);
    await tester.tap(find.text(shownWords.settingsSetReliabilityMaximum).last);
    await tester.pumpAndSettle();
    expect(app.thisPhone.settings['energy.reliability'], 'maximum');
  });

  testWidgets('says when it was off and why', (tester) async {
    app.outside.service = ServiceRun(
      since: app.now,
      start: ServiceStart.phoneOn,
      outage: Outage(
        from: app.now.subtract(const Duration(hours: 1)),
        to: app.now,
        reason: OutageReason.phoneOff,
      ),
    );
    await show(tester);
    await to(tester, 'Your agents were off');
    expect(find.textContaining('because the phone was off'), findsOneWidget);
  });

  testWidgets('says why the agents were stopped', (tester) async {
    app.outside.unwantedStop = UnwantedStop(
      app.now.subtract(const Duration(minutes: 5)),
      StopReason.memory,
    );
    await show(tester);
    await to(tester, 'Agents were stopped');
    expect(find.textContaining('needed the memory'), findsOneWidget);
  });

  testWidgets('says when it saves its battery, why, and what waits', (
    tester,
  ) async {
    addTearDown(() => FcHaptics.onlyForTouches = false);
    await show(tester);
    expect(find.text('The agents save battery'), findsNothing);
    app.thisPhone.energy.value = const PhoneEnergy(
      EnergyLevel.saver,
      EnergyReason.lowBattery,
    );
    await tester.pumpAndSettle();
    final why = await to(tester, 'The battery is low.');
    expect(find.text('The agents save battery'), findsOneWidget);
    // The screens do their part.
    expect(tester.element(why).fc.motion.reduced, isTrue);
    expect(FcHaptics.onlyForTouches, isTrue);

    app.thisPhone.energy.value = const PhoneEnergy(
      EnergyLevel.paused,
      EnergyReason.overheated,
    );
    await tester.pumpAndSettle();
    expect(find.text('Routines wait'), findsOneWidget);
    expect(find.text('The phone is too hot.'), findsOneWidget);

    app.thisPhone.energy.value = const PhoneEnergy();
    await tester.pumpAndSettle();
    expect(find.text('Routines wait'), findsNothing);
    expect(FcHaptics.onlyForTouches, isFalse);
  });

  group('broken', () {
    testWidgets('agents are started again', (tester) async {
      app.thisPhone.state.value = const PhoneBroken('db is malformed');
      await show(tester);
      expect(find.textContaining('db is malformed'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(app.thisPhone.calls, contains('restart'));
    });

    testWidgets('full storage says what to do', (tester) async {
      app.thisPhone.state.value = const PhoneBroken('x', isStorageFull: true);
      await show(tester);
      expect(find.textContaining('no space left'), findsOneWidget);
    });
  });

  testWidgets('offers Android a dark screen for a phone on a desk', (
    tester,
  ) async {
    await show(tester);
    await tester.tap(await to(tester, 'Dim the screen'));
    await tester.pumpAndSettle();
    expect(app.navigator.place.covers, [const ServerModeCover()]);
    expect(app.outside.isScreenKeptOn, isTrue);
  });

  group('on an iPhone', () {
    setUp(() {
      app = TestApp(isAndroid: false)..fillWithSamples();
      app.outside.isFree = null;
    });

    testWidgets('it answers all the time, and says what can end that', (
      tester,
    ) async {
      app.linux.state.value = const LinuxMissing(downloadBytes: 9);
      await show(tester);
      expect(find.text(shownWords.serverSwitchOnApple), findsOneWidget);
      expect(find.text(shownWords.serverApple), findsOneWidget);
      expect(find.textContaining('Android'), findsNothing);
      await tester.tap(find.text('Only while charging'));
      await tester.pumpAndSettle();
      expect(app.thisPhone.settings['energy.mode'], 'charging');
      expect(find.text(shownWords.serverChargingWhyApple), findsOneWidget);
      await tester.tap(find.text('Answer all the time'));
      await tester.pumpAndSettle();
      expect(app.thisPhone.settings['energy.mode'], 'open');
      expect(find.text(shownWords.serverApple), findsNothing);
      expect(find.text(shownWords.serverSwitchOff), findsOneWidget);
      await to(tester, 'Services');
      expect(find.text('Battery use'), findsNothing);
    });

    testWidgets('it leads to Linux', (tester) async {
      app.linux.state.value = const LinuxMissing(downloadBytes: 9);
      await show(tester);
      await to(tester, 'Linux');
      expect(find.text('Not installed'), findsOneWidget);
    });

    testWidgets('server mode keeps the screen on until it is closed', (
      tester,
    ) async {
      await show(tester);
      await tester.tap(await to(tester, 'Server mode'));
      await tester.pumpAndSettle();
      expect(app.navigator.place.covers, [const ServerModeCover()]);
      expect(app.outside.isScreenKeptOn, isTrue);
      app.navigator.uncover();
      await tester.pumpAndSettle();
      expect(app.outside.isScreenKeptOn, isFalse);
    });
  });
}
