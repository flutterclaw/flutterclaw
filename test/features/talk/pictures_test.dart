import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/speech.dart';

import '../../support/app_harness.dart';

const _answer =
    'Rain begins at four, so take the early train. Your meeting with Ines is '
    'at the station café anyway. I have moved the call to Friday.';

final class _Scene {
  _Scene({this.isElsewhere = false});

  final bool isElsewhere;
  final app = TestApp()..fillWithSamples();
  late final machine = isElsewhere ? app.fleet.find('studio')! : app.machine;
  late final chat = machine.addChat(title: 'The way home')
    ..pace = Duration.zero;

  Future<void> pump(WidgetTester tester, FcLook look) => app.pump(
    tester,
    at: Place(covers: [TalkCover(chat.ref)]),
    look: look,
    picture: true,
  );

  Future<void> say(WidgetTester tester, String text) async {
    app.speech.listening!.text.value = text;
    await tester.pump();
    await app.speech.listening!.finish();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }
}

Future<void> _shoot(
  WidgetTester tester,
  String name,
  FcLook look, {
  bool isStill = false,
}) async {
  await tester.pump(const Duration(milliseconds: 600));
  expect(tester.takeException(), isNull);
  if (isStill) {
    await tester.pump(const Duration(seconds: 3));
    // A text that scrolls and has a new size tells the screen reader so in one more frame.
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse, reason: name);
  }
  await tester.shoot('talk/$name ${_nameOf(look)}');
}

/// The smallest window is as well a Material one.
String _nameOf(FcLook look) =>
    look == AppLooks.smallest ? 'smallest' : look.name;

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

void main() {
  for (final MapEntry(key: window, value: look) in _unusual.entries) {
    testWidgets('a conversation, $window', (tester) async {
      final scene = _Scene();
      scene.chat.scripts = [
        [const Answer(_answer)],
        [AskUser((id, chat) => calendarAsk(chat, scene.app.now))],
      ];
      await scene.pump(tester, look);
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.takeException(), isNull);
      await tester.shoot('talk/listening $window');
      final reading = scene.app.speech.reading = Completer();
      await scene.say(tester, 'When do I have to leave today?');
      expect(tester.takeException(), isNull);
      await tester.shoot('talk/speaking $window');
      scene.app.speech.reading = null;
      reading.complete();
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await scene.say(tester, 'Move the call to Friday');
      expect(tester.takeException(), isNull);
      await tester.shoot('talk/asks $window');
    });
  }

  for (final look in AppLooks.all) {
    testWidgets('speaking, ${_nameOf(look)}', (tester) async {
      final scene = _Scene()
        ..chat.scripts = [
          [const Answer(_answer)],
        ];
      await scene.pump(tester, look);
      scene.app.speech.reading = Completer();
      await scene.say(tester, 'When do I have to leave today?');
      final first = scene.app.speech.reading!;
      scene.app.speech.reading = Completer();
      first.complete();
      scene.app.speech.voiceLevel.value = 0.5;
      await _shoot(tester, 'speaking', look);
      await scene.app.speech.hush();
    });

    testWidgets('asks, ${_nameOf(look)}', (tester) async {
      final scene = _Scene();
      scene.chat.scripts = [
        [AskUser((id, chat) => calendarAsk(chat, scene.app.now))],
      ];
      await scene.pump(tester, look);
      await scene.say(tester, 'Move the call to Friday');
      await _shoot(tester, 'asks', look);
    });
  }

  for (final look in [
    AppLooks.glass,
    AppLooks.glassDark,
    AppLooks.materialDark,
    AppLooks.materialLargeText,
  ]) {
    testWidgets('listening, ${look.name}', (tester) async {
      final scene = _Scene();
      await scene.pump(tester, look);
      await _shoot(tester, 'listening', look);
      scene.app.speech.listening!
        ..text.value = 'When do I have to'
        ..level.value = 0.7;
      await _shoot(tester, 'hearing', look);
    });

    testWidgets('working, ${look.name}', (tester) async {
      final scene = _Scene()
        ..chat.scripts = [
          [
            const UseTool(
              'web_search',
              arguments: {'query': 'Rain in Lisbon today'},
              takes: Duration(seconds: 9),
            ),
            const Answer(_answer),
          ],
        ];
      await scene.pump(tester, look);
      await scene.say(tester, 'When do I have to leave today?');
      await _shoot(tester, 'working', look);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('at rest, ${look.name}', (tester) async {
      final scene = _Scene();
      await scene.pump(tester, look);
      await tester.tap(find.bySemanticsLabel(shownWords.chatMute));
      await _shoot(tester, 'muted', look, isStill: true);
      await tester.tap(find.bySemanticsLabel(shownWords.chatUnmute));
      await tester.pump(const Duration(seconds: 31));
      await _shoot(tester, 'quiet', look, isStill: true);
    });

    testWidgets('not reachable, ${look.name}', (tester) async {
      final scene = _Scene(isElsewhere: true);
      scene.machine.link.value = const LinkNoNetwork();
      await scene.pump(tester, look);
      await scene.say(tester, 'When do I have to leave today?');
      await _shoot(tester, 'unreachable', look, isStill: true);
    });

    for (final obstacle in SpeechObstacle.values) {
      testWidgets('${obstacle.name}, ${look.name}', (tester) async {
        final scene = _Scene()..app.speech.obstacle = obstacle;
        await scene.pump(tester, look);
        await _shoot(tester, obstacle.name, look, isStill: true);
      });
    }
  }
}
