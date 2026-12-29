import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/linux_home.dart';
import 'package:flutterclaw/app/services/outside.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../../support/app_harness.dart';
import 'worlds.dart';

void main() {
  late TestApp app;

  setUp(() => app = TestApp()..fillWithSamples());

  Future<void> show(WidgetTester tester, List<Spot> trail) =>
      app.pump(tester, at: Place(covers: [SettingsCover(trail)]));

  List<String> calls() => app.thisPhone.calls;

  group('this phone', () {
    testWidgets('leads to everything that belongs to it', (tester) async {
      await show(tester, const [ThisPhoneSpot()]);
      expect(find.text('Pixel 9'), findsOneWidget);
      expect(find.text('Same network · 3 have access'), findsOneWidget);
      for (final (title, spot) in [
        ('Who can use this phone', isA<ConnectionsSpot>()),
        ('Messengers', isA<ChannelsSpot>()),
        ('What agents can use', isA<LendingSpot>()),
        ('Services', isA<ServicesSpot>()),
        ('Web search', isA<WebSearchSpot>()),
        ('Linux', isA<LinuxSpot>()),
      ]) {
        await tapOn(tester, find.text(title));
        final trail = (app.navigator.place.covers.last as SettingsCover).trail;
        expect(trail.last, spot, reason: title);
        app.navigator.place = const Place(
          covers: [
            SettingsCover([ThisPhoneSpot()]),
          ],
        );
        await tester.pumpAndSettle();
      }
    });

    testWidgets('says when Android holds the app back, until it does not', (
      tester,
    ) async {
      app.outside.isFree = false;
      await show(tester, const [ThisPhoneSpot()]);
      await reveal(tester, find.text('Battery use'));
      expect(find.textContaining('Android may hold back'), findsOneWidget);
      await tapOn(tester, find.text('Battery use'));
      expect(app.outside.calls, ['background']);

      app.outside.isFree = true;
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Unrestricted'), findsOneWidget);
      await tapOn(tester, find.text('Battery use'));
      expect(app.outside.calls.last, 'system settings');
    });

    testWidgets('says when the agents were off', (tester) async {
      app.outside.service = ServiceRun(
        since: app.now,
        start: ServiceStart.phoneOn,
        outage: Outage(
          from: app.now.subtract(const Duration(hours: 1)),
          to: app.now,
          reason: OutageReason.phoneOff,
        ),
      );
      await show(tester, const [ThisPhoneSpot()]);
      await reveal(tester, find.text('Your agents were off'));
      expect(find.textContaining('because the phone was off'), findsOneWidget);
    });

    testWidgets('says why the agents were stopped', (tester) async {
      await show(tester, const [ThisPhoneSpot()]);
      expect(find.text('Agents were stopped'), findsNothing);

      app.outside.unwantedStop = UnwantedStop(
        app.now.subtract(const Duration(minutes: 5)),
        StopReason.memory,
      );
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      await reveal(tester, find.text('Agents were stopped'));
      expect(find.textContaining('needed the memory'), findsOneWidget);
    });

    testWidgets('says nothing about the battery where nobody can tell', (
      tester,
    ) async {
      app.outside.isFree = null;
      await show(tester, const [ThisPhoneSpot()]);
      expect(find.text('Battery use'), findsNothing);

      app = TestApp(isAndroid: false)..fillWithSamples();
      await show(tester, const [ThisPhoneSpot()]);
      expect(find.text('Battery use'), findsNothing);
    });

    testWidgets('says when it saves its battery, why, and what waits', (
      tester,
    ) async {
      addTearDown(() => FcHaptics.onlyForTouches = false);
      await show(tester, const [ThisPhoneSpot()]);
      expect(find.text('The agents save battery'), findsNothing);
      app.thisPhone.energy.value = const PhoneEnergy(
        EnergyLevel.saver,
        EnergyReason.lowBattery,
      );
      await tester.pumpAndSettle();
      expect(find.text('The agents save battery'), findsOneWidget);
      expect(find.text('The battery is low.'), findsOneWidget);
      // The screens do their part.
      final design = tester.element(find.text('The battery is low.')).fc;
      expect(design.motion.reduced, isTrue);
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

    testWidgets('broken agents are started again', (tester) async {
      app.thisPhone.state.value = const PhoneBroken('db is malformed');
      await show(tester, const [ThisPhoneSpot()]);
      expect(find.textContaining('db is malformed'), findsOneWidget);
      await tapOn(tester, find.text('Try again'));
      expect(calls(), contains('restart'));
    });

    testWidgets('full storage says what to do', (tester) async {
      app.thisPhone.state.value = const PhoneBroken('x', isStorageFull: true);
      await show(tester, const [ThisPhoneSpot()]);
      expect(find.textContaining('no space left'), findsOneWidget);
    });
  });

  group('Linux', () {
    const page = [LinuxSpot()];

    testWidgets('is installed, and given up', (tester) async {
      await show(tester, page);
      await tapOn(tester, find.text('Install'));
      expect(app.linux.calls, ['install']);
      expect(find.textContaining('Installing'), findsOneWidget);
      await tapOn(tester, find.text('Cancel'));
      expect(app.linux.calls, ['install', 'cancel']);
      expect(find.text('Install'), findsOneWidget);
    });

    testWidgets('is removed after asking', (tester) async {
      app.linux.state.value = const LinuxReady(version: 'Alpine 3', bytes: 9);
      await show(tester, page);
      await tapOn(tester, find.text('Remove Linux'));
      expect(app.linux.calls, isEmpty);
      await tapOn(tester, find.text('Remove'));
      expect(app.linux.calls, ['remove']);
    });

    testWidgets('leads to a computer where it cannot be', (tester) async {
      app.linux.state.value = const LinuxUnsupported();
      await show(tester, page);
      expect(find.text('Not on this phone'), findsOneWidget);
      await tapOn(tester, find.text('Connect a machine'));
      expect(app.navigator.place.covers.last, isA<AddMachineCover>());
    });

    testWidgets('is missing in the edition and not in the phone', (
      tester,
    ) async {
      app.linux.state.value = const LinuxUnsupported(isLeftOut: true);
      await show(tester, const [ThisPhoneSpot()]);
      await tapOn(tester, find.text('Not in the app from Google Play'));
      expect(find.text('Not on this phone'), findsNothing);
      expect(find.textContaining('This phone can’t'), findsNothing);
      expect(find.textContaining('Google Play doesn’t let'), findsOneWidget);
      expect(find.text('Connect a machine'), findsOneWidget);
    });

    testWidgets('is not offered on an iPhone, whatever is reported', (
      tester,
    ) async {
      app = TestApp(isAndroid: false)..fillWithSamples();
      app.linux.state.value = const LinuxMissing(downloadBytes: 9);
      await show(tester, const [ThisPhoneSpot()]);
      expect(find.text('Services'), findsOneWidget);
      expect(find.text('Linux'), findsNothing);
    });

    testWidgets('has no install button on an iPhone', (tester) async {
      app = TestApp(isAndroid: false)..fillWithSamples();
      app.linux.state.value = const LinuxMissing(downloadBytes: 9);
      await show(tester, page);
      expect(find.text('Install'), findsNothing);
      expect(find.text('Not on iPhone and iPad'), findsOneWidget);
    });

    testWidgets('does not say zero bytes before the size is known', (
      tester,
    ) async {
      app.linux.state.value = const LinuxMissing(downloadBytes: 0);
      await show(tester, page);
      expect(find.textContaining('to download'), findsNothing);
    });
  });

  for (final look in [AppLooks.glass, AppLooks.material]) {
    for (final (name, trail) in [
      ('phone', const [ThisPhoneSpot()]),
      ('connections', const [ConnectionsSpot()]),
      ('connection', const [ConnectionsSpot(), ConnectionSpot('client-2')]),
      ('helper', const [ConnectionsSpot(), HelperSpot('tab-1')]),
      ('linux', const [LinuxSpot()]),
    ]) {
      testWidgets('$name can be tapped and read, ${look.name}', (tester) async {
        final semantics = tester.ensureSemantics();
        await app.pump(
          tester,
          at: Place(covers: [SettingsCover(trail)]),
          look: look,
        );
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
