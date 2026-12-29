import 'package:fc_design/fc_design.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/linux_home.dart';

import '../../support/app_harness.dart';
import 'worlds.dart';

void main() {
  late TestApp app;

  setUp(() => app = TestApp()..fillWithSamples());

  Future<void> show(WidgetTester tester, List<Spot> trail) =>
      app.pump(tester, at: Place(covers: [SettingsCover(trail)]));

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

    testWidgets('sends nobody to a computer where it cannot be', (
      tester,
    ) async {
      app.linux.state.value = const LinuxUnsupported();
      await show(tester, page);
      expect(find.text('Not on this phone'), findsOneWidget);
      expect(find.textContaining('work with files, the web'), findsOneWidget);
      expect(find.byType(FcButton), findsNothing);
    });

    testWidgets('is missing in the edition and not in the phone', (
      tester,
    ) async {
      app.linux.state.value = const LinuxUnsupported(isLeftOut: true);
      await show(tester, page);
      expect(find.text('Not in the app from Google Play'), findsOneWidget);
      expect(find.text('Not on this phone'), findsNothing);
      expect(find.textContaining('This phone can’t'), findsNothing);
      expect(find.textContaining('Google Play doesn’t let'), findsOneWidget);
      expect(find.textContaining('full edition'), findsOneWidget);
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
