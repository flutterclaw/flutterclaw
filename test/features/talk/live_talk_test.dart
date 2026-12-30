import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/app_lock.dart' show NativeUnlock;
import 'package:flutterclaw/app/services/speech.dart';
import 'package:flutterclaw/local/this_phone.dart' hide Live;

import '../../support/app_harness.dart';
import '../../support/fake_calls.dart';

final class _Scene {
  _Scene({String? chatId}) {
    app.fillWithSamples();
    app.thisPhone.voiceCalls.canHold = true;
    chat = app.machine.addChat(title: 'Trip', chatId: chatId)
      ..pace = Duration.zero;
  }

  final TestApp app = TestApp();
  late final FakeChat chat;

  FakeVoiceCalls get calls => app.thisPhone.voiceCalls;
  FakePhoneCall get call => calls.held.last;
  FakeOpenLine get line => app.line.lines.last;

  Future<void> pump(
    WidgetTester tester, {
    FcLook look = AppLooks.material,
    bool hasDoor = false,
    bool picture = false,
  }) async {
    await app.pump(
      tester,
      at: Place(covers: [TalkCover(chat.ref)]),
      look: look,
      hasDoor: hasDoor,
      settle: false,
      picture: picture,
    );
    await _pass(tester);
  }

  Future<void> emit(WidgetTester tester, List<CallEvent> events) async {
    events.forEach(call.emit);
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

CallSound _sound(int length) => CallSound(Uint8List(length));

void main() {
  testWidgets('a line that fails unexpectedly can be tried again', (
    tester,
  ) async {
    final scene = _Scene()..app.line.failure = StateError('broken');
    await scene.pump(tester);
    expect(find.text('Try again'), findsOneWidget);
    scene.app.line.failure = null;
    await tester.tap(find.text('Try again'));
    await _pass(tester);
    expect(scene.line.isOpen, isTrue);
    expect(find.text('Try again'), findsNothing);
  });

  testWidgets('both sides speak over one line', (tester) async {
    final scene = _Scene()..app.preferences.language.value = const Locale('de');
    await scene.pump(tester);
    expect(scene.app.speech.listenings, 0, reason: 'no recognizer');
    expect(scene.call.asked, scene.chat.ref.chatId);
    expect(scene.call.language, isNotEmpty);
    expect(scene.app.speech.isInTalk, isFalse);
    scene.line.hear([1, 2]);
    expect(scene.call.heard.toBytes(), [1, 2]);

    await scene.emit(tester, const [
      CallHeard(1, 'How long'),
      CallHeard(1, 'How long is it?'),
      CallSaid(1, 'Two hours.'),
    ]);
    await scene.emit(tester, [_sound(480)]);
    expect(find.text('How long is it?'), findsOneWidget);
    expect(find.text('Two hours.'), findsOneWidget);
    expect(find.text('How long'), findsNothing);
    expect(scene.line.played.length, 480);
    expect(scene.chat.sent, isEmpty, reason: 'the agent writes it down');
  });

  testWidgets('a tone says that it begins, and one that it ends', (
    tester,
  ) async {
    final scene = _Scene();
    await scene.pump(tester);
    expect(scene.line.tones, [CallTone.begun]);
    await scene.emit(tester, const [
      CallStep(CallPhase.reconnecting),
      CallStep(CallPhase.talking),
    ]);
    expect(scene.line.tones, [CallTone.begun]);
    await tester.tap(find.bySemanticsLabel('End'));
    await _pass(tester);
    expect(scene.line.tones, CallTone.values);
    expect(scene.app.speech.tones, isEmpty);
  });

  testWidgets('a tap takes the word from the agent', (tester) async {
    final scene = _Scene();
    await scene.pump(tester, look: AppLooks.material);
    await scene.emit(tester, [_sound(480)]);
    final interrupt = scene.app.navigator.place.covers;
    expect(interrupt, isNotEmpty);
    await tester.tap(find.text('Tap to interrupt'));
    await _pass(tester);
    expect(scene.line.hushes, 1);
    expect(scene.call.hushes, 1);
    expect(find.text('Tap to interrupt'), findsNothing);
    expect(scene.line.isOpen, isTrue);
  });

  testWidgets('so does the voice of the user', (tester) async {
    final scene = _Scene();
    await scene.pump(tester);
    await scene.emit(tester, [_sound(480), const CallHushed()]);
    expect(scene.line.hushes, 1);
    expect(scene.call.hushes, 0);
    expect(find.text('Listening'), findsOneWidget);
  });

  testWidgets('a permission is given with a finger', (tester) async {
    final scene = _Scene();
    await scene.pump(tester);
    scene.chat.scripts = const [];
    unawaited(
      scene.chat.play([
        AskUser((id, chat) => calendarAsk(chat, scene.app.now)),
        const Answer('Moved.'),
      ]),
    );
    await scene.emit(tester, const [CallStep(CallPhase.asking)]);
    expect(scene.app.speech.said, ['I need your answer on the screen.']);
    expect(find.text('Needs you'), findsOneWidget);
    await tester.tap(find.text('Allow once'));
    await scene.emit(tester, const [CallStep(CallPhase.talking)]);
    expect(scene.chat.calls, contains('decide once'));
    expect(find.text('Allow once'), findsNothing);
    expect(find.text('Listening'), findsOneWidget);
    expect(scene.call.isOver, isFalse);
  });

  testWidgets('muted, and heard again', (tester) async {
    final scene = _Scene();
    await scene.pump(tester);
    await tester.tap(find.bySemanticsLabel('Mute'));
    await _pass(tester);
    expect(find.text('Muted'), findsOneWidget);
    expect((scene.line.isMuted, scene.call.mutes), (true, 1));
    await tester.tap(find.bySemanticsLabel('Unmute'));
    await _pass(tester);
    expect(scene.line.isMuted, isFalse);
  });

  testWidgets('End turns the microphone and the connection off', (
    tester,
  ) async {
    final scene = _Scene();
    await scene.pump(tester);
    await tester.tap(find.bySemanticsLabel('End'));
    await tester.pumpAndSettle();
    expect(scene.app.navigator.place.covers, isEmpty);
    expect(scene.line.isOpen, isFalse);
    expect(scene.call.isOver, isTrue);
  });

  testWidgets('ends also while it is about to begin', (tester) async {
    final scene = _Scene();
    await scene.app.pump(
      tester,
      at: Place(covers: [TalkCover(scene.chat.ref)]),
      look: AppLooks.material,
      settle: false,
    );
    await tester.tap(find.bySemanticsLabel('End'));
    await tester.pumpAndSettle();
    expect(scene.app.line.isOpen, isFalse);
    expect(scene.calls.held.every((call) => call.isOver), isTrue);
  });

  testWidgets('goes on in the background and while the phone is locked', (
    tester,
  ) async {
    final scene = _Scene();
    await scene.pump(tester);
    _life(tester, const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]);
    expect(scene.line.isMuted, isFalse);
    scene.call.emit(_sound(480));
    expect(scene.line.played.length, 480);
    _life(tester, const [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
    await _pass(tester);
    expect(scene.line.isMuted, isFalse);
    expect(scene.calls.held, hasLength(1));
  });

  testWidgets('in front of the locked app nobody hears or speaks', (
    tester,
  ) async {
    final scene = _Scene();
    await scene.pump(tester, hasDoor: true);
    scene.app.preferences.isLocked.value = true;
    scene.app.owner
      ..person = null
      ..away = const Duration(minutes: 1);
    _life(tester, [AppLifecycleState.inactive, AppLifecycleState.hidden]);
    _life(tester, [AppLifecycleState.inactive, AppLifecycleState.resumed]);
    await _pass(tester);
    expect(scene.app.lock.isOpen, isFalse);
    expect(scene.line.isMuted, isTrue);
    scene.call.emit(_sound(480));
    expect(scene.line.played.length, 0);

    scene.app.owner.answer(NativeUnlock.yes);
    await _pass(tester);
    expect(scene.line.isMuted, isFalse);
    expect(scene.call.isOver, isFalse);
  });

  testWidgets('a new chat goes on where the call was written down', (
    tester,
  ) async {
    final scene = _Scene(chatId: 'new:1');
    await scene.pump(tester);
    await tester.tap(find.bySemanticsLabel('Keyboard'));
    await _pass(tester);
    expect(scene.call.isOver, isFalse);
    final spot = scene.app.navigator.place.trailOf(Destination.chats).single;
    expect((spot as ChatSpot).chat.chatId, 'called');
  });

  group('without a call', () {
    testWidgets('the phone listens and reads aloud', (tester) async {
      final scene = _Scene()..calls.canHold = false;
      await scene.pump(tester);
      expect(scene.app.speech.isListening, isTrue);
      expect(scene.app.line.lines, isEmpty);
      expect(
        find.text(
          'The live call did not work. Your agent listens the usual way now.',
        ),
        findsNothing,
      );
    });

    testWidgets('and says so when one was to be expected', (tester) async {
      final scene = _Scene()..calls.trouble = const Trouble(TroubleKind.busy);
      await scene.pump(tester);
      expect(scene.app.speech.isListening, isTrue);
      expect(scene.line.isOpen, isFalse);
      expect(
        find.text(
          'The live call did not work. Your agent listens the usual way now.',
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('because the microphone is not allowed', (tester) async {
      final scene = _Scene()..app.line.obstacle = SpeechObstacle.notAllowed;
      await scene.pump(tester);
      expect(find.text('The microphone is off'), findsOneWidget);
      expect(scene.calls.held, isEmpty);
      scene.app.line.obstacle = null;
      _life(tester, const [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]);
      await _pass(tester);
      expect(find.text('Listening'), findsOneWidget);
      expect(scene.calls.held, hasLength(1));
    });
  });

  group('it stops', () {
    Future<void> goOn(WidgetTester tester, _Scene scene) async {
      expect(scene.line.isOpen, isFalse);
      expect(scene.call.isOver, isTrue);
      expect(find.text('Before that'), findsOneWidget);
      await tester.tap(find.text('Tap to continue'));
      await _pass(tester);
      expect(scene.calls.held, hasLength(2));
      expect(scene.line.isOpen, isTrue);
      expect(find.text('Before that'), findsOneWidget);
    }

    testWidgets('when the connection breaks', (tester) async {
      final scene = _Scene();
      await scene.pump(tester);
      await scene.emit(tester, const [CallHeard(1, 'Before that')]);
      scene.call.finish(const Trouble(TroubleKind.unreachable));
      await _pass(tester);
      expect(find.text('The call was cut off'), findsOneWidget);
      expect(scene.app.speech.said, ['The call was cut off']);
      await goOn(tester, scene);
    });

    testWidgets('when nobody says anything', (tester) async {
      final scene = _Scene();
      await scene.pump(tester);
      await scene.emit(tester, const [CallHeard(1, 'Before that')]);
      scene.call.finish();
      await _pass(tester);
      expect(find.text('Paused'), findsOneWidget);
      expect(scene.app.speech.said, isEmpty);
      await goOn(tester, scene);
    });

    testWidgets('when the headphones go away', (tester) async {
      final scene = _Scene();
      await scene.pump(tester);
      await scene.emit(tester, const [CallHeard(1, 'Before that')]);
      scene.line.breakDown(SpeechBreak.headphonesGone);
      await _pass(tester);
      expect(find.text('Headphones disconnected'), findsOneWidget);
      await goOn(tester, scene);
    });
  });

  for (final look in [AppLooks.glass, AppLooks.material]) {
    testWidgets('a live call, ${look.name}', (tester) async {
      final scene = _Scene();
      await scene.pump(tester, look: look, picture: true);
      await scene.emit(tester, [
        const CallHeard(1, 'Will I get home dry tonight?'),
        const CallSaid(1, 'Rain begins at four, so take the early train.'),
        _sound(480),
      ]);
      expect(tester.takeException(), isNull);
      await tester.shoot('talk/live ${look.name}');
    });
  }
}
