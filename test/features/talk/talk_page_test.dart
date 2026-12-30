import 'dart:async';

import 'package:fc_design/fc_design.dart' show FcCallStrip;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/app_lock.dart' show NativeUnlock;
import 'package:flutterclaw/app/services/speech.dart';
import 'package:flutterclaw/features/settings/voice_preferences.dart';

import '../../support/app_harness.dart';

final class _Scene {
  _Scene({FakeMachine? machine, String? chatId}) {
    app.fillWithSamples();
    chat = (machine ?? app.machine).addChat(title: 'Trip', chatId: chatId)
      ..pace = Duration.zero;
  }

  final TestApp app = TestApp();
  bool hasDoor = false;
  late final FakeChat chat;
  FakeSpeech get speech => app.speech;

  Future<void> pump(
    WidgetTester tester, {
    Map<Destination, List<Spot>> trails = const {},
    FcLook? look,
  }) => app.pump(
    tester,
    at: Place(trails: trails, covers: [TalkCover(chat.ref)]),
    look: look ?? AppLooks.material,
    hasDoor: hasDoor,
    settle: false,
  );

  Future<void> say(WidgetTester tester, String text) async {
    speech.listening!.text.value = text;
    await tester.pump();
    await speech.listening!.finish();
    await _pass(tester);
  }
}

/// The orb moves as long as somebody has the word, so nothing ever settles.
Future<void> _pass(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void _life(WidgetTester tester, List<AppLifecycleState> states) {
  for (final state in states) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

void main() {
  testWidgets('offers TinyASR where the phone itself listens', (tester) async {
    final scene = _Scene();
    await scene.pump(tester);
    await _pass(tester);
    await tester.tap(find.text('Download'));
    await _pass(tester);
    expect(scene.app.ownRecognition.calls, ['on']);
    expect(find.text('Try TinyASR'), findsNothing);
  });

  testWidgets('does not ask again about TinyASR', (tester) async {
    final scene = _Scene();
    await scene.pump(tester);
    await _pass(tester);
    await tester.tap(find.text('Not now'));
    await _pass(tester);
    expect(find.text('Try TinyASR'), findsNothing);
    expect(
      VoicePreferences(scene.app.preferences).declinedTinyAsr.value,
      isTrue,
    );
  });

  testWidgets('a question and its answer', (tester) async {
    final scene = _Scene()
      ..chat.scripts = [
        [const Answer('**Two** hours.')],
      ];
    await scene.pump(tester);
    await _pass(tester);
    expect(find.text('Listening'), findsOneWidget);
    expect(find.text('Say something, or ask a question.'), findsOneWidget);
    await scene.say(tester, 'How long is it?');
    expect(scene.chat.sent.single.text, 'How long is it?');
    expect(find.text('How long is it?'), findsOneWidget);
    expect(find.text('Two hours.'), findsOneWidget);
    expect(find.text('Say something, or ask a question.'), findsNothing);
  });

  testWidgets('a tap on the orb interrupts', (tester) async {
    final scene = _Scene();
    await scene.pump(tester);
    await _pass(tester);
    scene.speech.reading = Completer();
    await scene.say(tester, 'Tell me');
    expect(find.text('Speaking'), findsOneWidget);
    await tester.tap(find.text('Tap to interrupt'));
    await _pass(tester);
    expect(find.text('Listening'), findsOneWidget);
    expect(scene.speech.isSpeaking.value, isFalse);
  });

  testWidgets('a tap on the orb adds something while the agent works', (
    tester,
  ) async {
    final scene = _Scene()
      ..chat.scripts = [
        [
          const UseTool('web_search', takes: Duration(seconds: 5)),
          const Answer('Dry.'),
        ],
      ];
    await scene.pump(tester);
    await _pass(tester);
    await scene.say(tester, 'Will it rain?');
    expect(scene.speech.isListening, isFalse);
    await tester.tap(find.text('Tap to add something'));
    await _pass(tester);
    expect(scene.speech.isListening, isTrue);
    await tester.pump(const Duration(seconds: 12));
    await _pass(tester);
  });

  testWidgets('a tap on the orb says that one has finished', (tester) async {
    final scene = _Scene()..chat.scripts = [];
    await scene.pump(tester);
    await _pass(tester);
    scene.speech.listening!.text.value = 'That is all';
    await _pass(tester);
    await tester.tap(find.text('Listening'));
    await _pass(tester);
    expect(scene.chat.sent.single.text, 'That is all');
  });

  testWidgets('the microphone goes off when the machine is removed', (
    tester,
  ) async {
    final app = TestApp();
    final studio = FakeMachine(id: 'studio', name: 'Studio Mac');
    app.fleet.add(studio);
    final chat = studio.addChat(title: 'Trip');
    await app.pump(
      tester,
      at: Place(covers: [TalkCover(chat.ref)]),
      settle: false,
    );
    await _pass(tester);
    expect(app.speech.isListening, isTrue);
    await app.fleet.remove('studio');
    await _pass(tester);
    expect(app.speech.isListening, isFalse);
    expect(app.speech.isInTalk, isFalse);
    expect(find.text('Listening'), findsNothing);
  });

  testWidgets('somebody else is asked for', (tester) async {
    final scene = _Scene();
    await scene.pump(tester);
    await _pass(tester);
    scene.speech.listening!.text.value = 'I was just';
    await tester.pump();
    final other = scene.app.machine.addChat(title: 'Other')
      ..pace = Duration.zero
      ..scripts = [
        [const Answer('Hello.')],
      ];
    scene.app.navigator.cover(TalkCover(other.ref));
    await _pass(tester);
    expect(find.text('Listening'), findsOneWidget);
    expect(scene.speech.isInTalk, isTrue);
    await scene.say(tester, 'Who is there?');
    expect(other.sent.single.text, 'Who is there?');
    expect(scene.chat.sent, isEmpty);
    expect(scene.chat.draft.value.text, 'I was just');
  });

  testWidgets('says what the agent does', (tester) async {
    final scene = _Scene()
      ..chat.scripts = [
        [
          const UseTool(
            'web_search',
            arguments: {'query': 'rain'},
            takes: Duration(seconds: 5),
          ),
          const Answer('Dry.'),
        ],
      ];
    await scene.pump(tester);
    await _pass(tester);
    await scene.say(tester, 'Will it rain?');
    expect(find.text('Thinking'), findsNothing);
    expect(find.text('Tap to add something'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await _pass(tester);
    expect(scene.speech.said, ['Dry.']);
  });

  testWidgets('a permission is given with a finger', (tester) async {
    final scene = _Scene();
    scene.chat.scripts = [
      [
        AskUser((id, chat) => calendarAsk(chat, scene.app.now)),
        const Answer('Moved.'),
      ],
    ];
    await scene.pump(tester);
    await _pass(tester);
    await scene.say(tester, 'Move the call');
    expect(scene.speech.said, ['I need your answer on the screen.']);
    expect(scene.speech.isListening, isFalse);
    await tester.tap(find.text('Allow once'));
    await _pass(tester);
    expect(scene.chat.calls, contains('decide once'));
    expect(scene.speech.said.last, 'Moved.');
    expect(find.text('Allow once'), findsNothing);
    expect(scene.speech.isListening, isTrue);
  });

  testWidgets('muted, and heard again', (tester) async {
    final scene = _Scene();
    await scene.pump(tester);
    await _pass(tester);
    await tester.tap(find.bySemanticsLabel('Mute'));
    await tester.pumpAndSettle();
    expect(find.text('Muted'), findsOneWidget);
    expect(scene.speech.isListening, isFalse);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.tap(find.bySemanticsLabel('Unmute'));
    await _pass(tester);
    expect(scene.speech.isListening, isTrue);
  });

  testWidgets('End leaves everything off', (tester) async {
    final scene = _Scene();
    await scene.pump(tester);
    await _pass(tester);
    await tester.tap(find.bySemanticsLabel('End'));
    await tester.pumpAndSettle();
    expect(scene.app.navigator.place.covers, isEmpty);
    expect(scene.speech.isListening, isFalse);
    expect(scene.speech.isInTalk, isFalse);
  });

  testWidgets('Keyboard uncovers the chat below, and the talk goes on', (
    tester,
  ) async {
    final scene = _Scene();
    final spot = ChatSpot(scene.chat.ref);
    await scene.pump(
      tester,
      trails: {
        Destination.chats: [spot],
      },
    );
    await _pass(tester);
    scene.speech.listening!.text.value = 'Half a thought';
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Keyboard'));
    await _pass(tester);
    final place = scene.app.navigator.place;
    expect(place.covers, isEmpty);
    expect(place.trailOf(Destination.chats), [spot]);
    expect(scene.speech.isListening, isTrue);
    expect(scene.chat.sent, isEmpty);
    await scene.say(tester, 'Half a thought, and the rest');
    expect(scene.chat.sent.single.text, 'Half a thought, and the rest');
  });

  testWidgets('what was not sent at the end is in the chat below', (
    tester,
  ) async {
    final scene = _Scene();
    await scene.pump(
      tester,
      trails: {
        Destination.chats: [ChatSpot(scene.chat.ref)],
      },
    );
    await _pass(tester);
    scene.speech.listening!.text.value = 'Half a thought';
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('End'));
    await tester.pumpAndSettle();
    expect(scene.chat.draft.value.text, 'Half a thought');
    expect(scene.chat.sent, isEmpty);
    expect(find.text('Half a thought').hitTestable(), findsOneWidget);
  });

  testWidgets('also after something was written there', (tester) async {
    final scene = _Scene()..chat.scripts = const [];
    final spot = ChatSpot(scene.chat.ref);
    await scene.app.pump(
      tester,
      at: Place(
        trails: {
          Destination.chats: [spot],
        },
      ),
      look: AppLooks.material,
    );
    await tester.enterText(find.byType(EditableText), 'Good morning');
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Send'));
    await tester.pumpAndSettle();
    expect(scene.chat.sent.single.text, 'Good morning');
    scene.app.navigator.cover(TalkCover(scene.chat.ref));
    await _pass(tester);
    scene.speech.listening!.text.value = 'Half a thought';
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('End'));
    await tester.pumpAndSettle();
    expect(find.text('Half a thought').hitTestable(), findsOneWidget);
  });

  testWidgets('Keyboard opens the chat when it was not there', (tester) async {
    final scene = _Scene();
    await scene.pump(tester);
    await _pass(tester);
    await tester.tap(find.bySemanticsLabel('Keyboard'));
    await _pass(tester);
    expect(tester.testTextInput.isVisible, isTrue);
    expect(scene.speech.isListening, isTrue);
    expect(scene.app.navigator.place.trailOf(Destination.chats), [
      ChatSpot(scene.chat.ref),
    ]);
  });

  testWidgets('a picture goes along', (tester) async {
    const file = FakeFile(id: 'f', name: 'a.jpg', mimeType: 'image/jpeg');
    final scene = _Scene()..app.outside.chosen = const [file];
    await scene.pump(tester);
    await _pass(tester);
    await tester.tap(find.bySemanticsLabel('Take a photo'));
    await _pass(tester);
    expect(find.text('Goes with one picture'), findsOneWidget);
    expect(scene.speech.isListening, isTrue);
    await scene.say(tester, 'What is this?');
    expect(scene.chat.sent.single.files, [file]);
  });

  testWidgets('without a camera the conversation goes on', (tester) async {
    final scene = _Scene()
      ..app.outside.nextTrouble = const Trouble(TroubleKind.notAllowed);
    await scene.pump(tester);
    await _pass(tester);
    await tester.tap(find.bySemanticsLabel('Take a photo'));
    await _pass(tester);
    expect(scene.speech.isListening, isTrue);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('in the background nobody hears', (tester) async {
    final scene = _Scene();
    await scene.pump(tester);
    await _pass(tester);
    _life(tester, [AppLifecycleState.inactive]);
    await _pass(tester);
    // A question of the system lies over the app.
    expect(scene.speech.isListening, isTrue);
    _life(tester, [AppLifecycleState.hidden, AppLifecycleState.paused]);
    expect(scene.speech.isListening, isFalse);
    expect(scene.speech.isInTalk, isFalse);
    _life(tester, [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
    await _pass(tester);
    expect(scene.speech.isListening, isTrue);
  });

  testWidgets('in front of the locked app nobody hears', (tester) async {
    final scene = _Scene()..hasDoor = true;
    await scene.pump(tester);
    await _pass(tester);
    expect(scene.speech.isListening, isTrue);

    scene.app.preferences.isLocked.value = true;
    scene.app.owner
      ..person = null
      ..away = const Duration(minutes: 1);
    _life(tester, [AppLifecycleState.inactive, AppLifecycleState.hidden]);
    _life(tester, [AppLifecycleState.inactive, AppLifecycleState.resumed]);
    await _pass(tester);
    expect(scene.app.lock.isOpen, isFalse);
    expect(scene.speech.isListening, isFalse);
    expect(scene.speech.isInTalk, isFalse);

    scene.app.owner.answer(NativeUnlock.yes);
    await _pass(tester);
    expect(scene.speech.isListening, isTrue);
  });

  testWidgets('it goes on below another cover', (tester) async {
    final scene = _Scene();
    await scene.pump(tester);
    await _pass(tester);
    scene.app.navigator.cover(const SettingsCover());
    await _pass(tester);
    expect(scene.speech.isListening, isTrue);
    expect(find.byType(FcCallStrip), findsOneWidget);
    scene.app.navigator.uncover();
    await _pass(tester);
    expect(scene.speech.isListening, isTrue);
  });

  group('the microphone cannot be used', () {
    testWidgets('not allowed: settings, and back', (tester) async {
      final scene = _Scene()..speech.obstacle = SpeechObstacle.notAllowed;
      await scene.pump(tester);
      await tester.pumpAndSettle();
      expect(find.text('The microphone is off'), findsOneWidget);
      expect(find.bySemanticsLabel('Mute'), findsNothing);
      await tester.tap(find.text('Open settings'));
      await tester.pumpAndSettle();
      expect(scene.app.outside.calls, ['system settings']);
      scene.speech.obstacle = null;
      _life(tester, [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]);
      await _pass(tester);
      expect(find.text('Listening'), findsOneWidget);
    });

    testWidgets('in use: try again', (tester) async {
      final scene = _Scene()..speech.obstacle = SpeechObstacle.busy;
      await scene.pump(tester);
      await tester.pumpAndSettle();
      scene.speech.obstacle = null;
      await tester.tap(find.text('Try again'));
      await _pass(tester);
      expect(find.text('Listening'), findsOneWidget);
    });

    testWidgets('impossible: write instead', (tester) async {
      final scene = _Scene()..speech.obstacle = SpeechObstacle.unsupported;
      await scene.pump(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Write instead'));
      await tester.pumpAndSettle();
      expect(scene.app.navigator.place.trailOf(Destination.chats), [
        ChatSpot(scene.chat.ref),
      ]);
    });
  });

  testWidgets('a machine that was removed', (tester) async {
    final scene = _Scene();
    await scene.app.pump(
      tester,
      at: const Place(
        covers: [TalkCover(ChatRef(machineId: 'x', agentId: 'y', chatId: 'z'))],
      ),
    );
    expect(tester.takeException(), isNull);
    expect(scene.speech.listenings, 0);
  });

  for (final look in [AppLooks.glass, AppLooks.material]) {
    testWidgets('everybody can use it, ${look.name}', (tester) async {
      final semantics = tester.ensureSemantics();
      final scene = _Scene();
      await scene.pump(tester, look: look);
      await _pass(tester);
      await tester.pump(const Duration(seconds: 31));
      await tester.pumpAndSettle();
      expect(find.text('Paused'), findsOneWidget);
      await expectLater(
        tester,
        meetsGuideline(
          look.language.isApple
              ? iOSTapTargetGuideline
              : androidTapTargetGuideline,
        ),
      );
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      expect(tester.binding.hasScheduledFrame, isFalse);
      semantics.dispose();
    });
  }
}
