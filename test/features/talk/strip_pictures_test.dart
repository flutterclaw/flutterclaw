import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/app_harness.dart';

const _unusual = {
  'mirrored': FcLook(
    DesignLanguage.glass,
    direction: TextDirection.rtl,
    padding: EdgeInsets.only(top: 59, bottom: 34),
  ),
  'largest text': FcLook(
    DesignLanguage.glass,
    size: Size(375, 812),
    textScale: 3.1,
    padding: EdgeInsets.only(top: 47, bottom: 34),
  ),
  'smallest large text': FcLook(
    DesignLanguage.material,
    size: Size(320, 569),
    textScale: 2,
    padding: EdgeInsets.only(top: 24),
  ),
  'on its side': FcLook(DesignLanguage.material, size: Size(800, 360)),
};

Future<void> _pass(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// A talk that goes on in small: above its chat, above settings, and while it
/// needs the user.
void main() {
  final looks = {
    for (final look in AppLooks.all)
      look == AppLooks.smallest ? 'smallest' : look.name: look,
    ..._unusual,
  };
  for (final MapEntry(key: name, value: look) in looks.entries) {
    testWidgets('a talk in small, $name', (tester) async {
      final app = TestApp()..fillWithSamples();
      final chat = app.chatNamed('Trip to Lisbon')
        ..pace = Duration.zero
        ..scripts = [
          [AskUser((id, chat) => calendarAsk(chat, app.now))],
        ];
      await app.pump(
        tester,
        at: Place(
          trails: {
            Destination.chats: [ChatSpot(chat.ref)],
          },
          covers: [TalkCover(chat.ref)],
        ),
        look: look,
        settle: false,
        picture: true,
      );
      await _pass(tester);
      app.navigator.uncover();
      await _pass(tester);
      app.speech.listening!
        ..text.value = 'Move the call to Friday'
        ..level.value = 0.6;
      await _pass(tester);
      expect(tester.takeException(), isNull);
      await tester.shoot('strip/chat $name');

      app.navigator.cover(const SettingsCover());
      await _pass(tester);
      expect(tester.takeException(), isNull);
      await tester.shoot('strip/settings $name');

      app.navigator.uncover();
      await app.speech.listening!.finish();
      await _pass(tester);
      expect(tester.takeException(), isNull);
      await tester.shoot('strip/asks $name');
      await tester.pump(const Duration(seconds: 10));
    });
  }
}
