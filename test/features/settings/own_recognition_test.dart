import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart' show Scrollable;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/own_recognition.dart';
import 'package:flutterclaw/words/words.dart';

import '../../support/app_harness.dart';

const int _size = 32 * 1000 * 1000;

void main() {
  Future<TestApp> open(
    WidgetTester tester,
    OwnRecognitionState state, {
    Spot spot = const VoiceSpot(),
    FcLook look = AppLooks.material,
  }) async {
    final app = TestApp()..fillWithSamples();
    app.ownRecognition.state.value = state;
    await app.pump(
      tester,
      at: const Place().covered(SettingsCover([spot])),
      look: look,
      picture: true,
    );
    return app;
  }

  Future<void> show(WidgetTester tester, Finder found) async {
    await tester.scrollUntilVisible(
      found,
      200,
      scrollable: find
          .descendant(
            of: find.byType(FcPage).last,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pump(const Duration(seconds: 1));
  }

  Finder row() => find.widgetWithText(FcSwitchRow, shownWords.settingsHear);

  testWidgets('the switch says what it downloads, and does it', (tester) async {
    final app = await open(tester, const OwnRecognitionOff(_size));
    await show(tester, row());
    expect(
      find.text(shownWords.settingsHearSize(shownWords.bytes(_size))),
      findsOneWidget,
    );
    await tester.tap(row());
    await tester.pump(const Duration(seconds: 1));
    expect(app.ownRecognition.calls, ['on']);
    expect(find.byType(FcProgress), findsOneWidget);
    await tester.tap(row());
    await tester.pump(const Duration(seconds: 1));
    expect(app.ownRecognition.calls, ['on', 'off']);
    expect(find.byType(FcProgress), findsNothing);
  });

  testWidgets('a failure can be tried again', (tester) async {
    final app = await open(
      tester,
      const OwnRecognitionMissing(_size, trouble: DownloadTrouble.connection),
    );
    await show(tester, find.text(shownWords.appTryAgain));
    expect(find.text(shownWords.settingsHearNoConnection), findsOneWidget);
    await tester.tap(find.text(shownWords.appTryAgain));
    await tester.pump(const Duration(seconds: 1));
    expect(app.ownRecognition.calls, ['on']);
  });

  testWidgets('a language it does not know cannot be turned on', (
    tester,
  ) async {
    await open(tester, const OwnRecognitionOff(null));
    await show(tester, row());
    expect(tester.widget<FcSwitchRow>(row()).onChanged, isNull);
    expect(find.text(shownWords.settingsHearUnknown), findsOneWidget);
  });

  testWidgets('a phone that cannot run it does not offer it', (tester) async {
    await open(tester, const OwnRecognitionImpossible());
    await show(tester, find.text(shownWords.settingsVoiceSendDictated));
    expect(
      find.text(shownWords.settingsHear, skipOffstage: false),
      findsNothing,
    );
  });

  testWidgets('the page about privacy says who listens', (tester) async {
    await open(tester, const OwnRecognitionReady(), spot: const PrivacySpot());
    expect(find.text(shownWords.settingsPrivacySpeechOwn), findsOneWidget);
  });

  for (final look in [
    AppLooks.glass,
    AppLooks.materialDark,
    AppLooks.materialLargeText,
  ]) {
    for (final (name, state) in const [
      ('off', OwnRecognitionOff(_size)),
      ('loading', OwnRecognitionLoading(0.4)),
      ('ready', OwnRecognitionReady()),
      ('other', OwnRecognitionMissing(_size)),
    ]) {
      testWidgets('$name, ${look.name}', (tester) async {
        await open(tester, state, look: look);
        await show(tester, row());
        expect(tester.takeException(), isNull);
        await tester.shoot('settings/hear $name ${look.name}');
      });
    }
  }
}
