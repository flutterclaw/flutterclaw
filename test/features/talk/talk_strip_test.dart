import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/app_lock.dart' show NativeUnlock;
import 'package:flutterclaw/app/services/speech.dart';
import 'package:flutterclaw/local/this_phone.dart' hide Live;

import '../../support/app_harness.dart';

final class _Scene {
  _Scene({bool isLive = false}) {
    app.fillWithSamples();
    app.thisPhone.voiceCalls.canHold = isLive;
    chat = app.machine.addChat(title: 'Trip')..pace = Duration.zero;
  }

  final app = TestApp();
  late final FakeChat chat;

  Place _place({required bool isTalking}) => Place(
    trails: {
      Destination.chats: [ChatSpot(chat.ref)],
    },
    covers: [if (isTalking) TalkCover(chat.ref)],
  );

  Future<void> pump(
    WidgetTester tester, {
    FcLook look = AppLooks.material,
    bool hasDoor = false,
    bool isTalking = true,
  }) async {
    await app.pump(
      tester,
      at: _place(isTalking: isTalking),
      look: look,
      hasDoor: hasDoor,
      settle: false,
    );
    await _pass(tester);
  }

  Future<void> say(WidgetTester tester, String text) async {
    app.speech.listening!.text.value = text;
    await tester.pump();
    await app.speech.listening!.finish();
    await _pass(tester);
  }

  List<Cover> get covers => app.navigator.place.covers;
}

/// The orb moves as long as somebody has the word, so nothing ever settles.
Future<void> _pass(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

final Finder _strip = find.byType(FcCallStrip);

Finder _inStrip(Finder finder) => find.descendant(of: _strip, matching: finder);

void main() {
  for (final isLive in [false, true]) {
    testWidgets('small and large again, ${isLive ? 'live' : 'plain'}', (
      tester,
    ) async {
      final scene = _Scene(isLive: isLive);
      await scene.pump(tester);
      bool isOn() => isLive
          ? !scene.app.thisPhone.voiceCalls.held.single.isOver
          : scene.app.speech.isListening;
      expect(_strip, findsNothing);
      await tester.tap(find.bySemanticsLabel('Minimize'));
      await _pass(tester);
      expect(scene.covers, isEmpty);
      expect(isOn(), isTrue);
      expect(_inStrip(find.text('Listening')), findsOneWidget);

      scene.app.navigator.go(Destination.routines);
      await _pass(tester);
      expect(_strip, findsOneWidget);
      await tester.tap(_inStrip(find.text('Listening')));
      await _pass(tester);
      expect(scene.covers, [TalkCover(scene.chat.ref)]);
      expect(_strip, findsNothing);
      expect(isOn(), isTrue);

      // The back button of Android.
      await tester.binding.handlePopRoute();
      await _pass(tester);
      expect(scene.covers, isEmpty);
      expect(isOn(), isTrue);

      await tester.tap(find.bySemanticsLabel('End'));
      await tester.pumpAndSettle();
      expect(_strip, findsNothing);
      expect(scene.app.speech.isListening, isFalse);
      expect(scene.app.speech.isInTalk, isFalse);
      expect(scene.app.line.isOpen, isFalse);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });
  }

  testWidgets('says what the agent does, and that it needs the user', (
    tester,
  ) async {
    final scene = _Scene();
    scene.chat.scripts = [
      [
        const UseTool('web_search', takes: Duration(seconds: 5)),
        AskUser((id, chat) => calendarAsk(chat, scene.app.now)),
        const Answer('Moved.'),
      ],
    ];
    await scene.pump(tester);
    scene.app.navigator.uncover();
    await _pass(tester);
    await scene.say(tester, 'Move the call');
    expect(_inStrip(find.text('Listening')), findsNothing);
    expect(_inStrip(find.text('Needs you')), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await _pass(tester);
    expect(_inStrip(find.text('Needs you')), findsOneWidget);
    await scene.app.speech.hush();
  });

  testWidgets('mutes, and goes on after a rest', (tester) async {
    final scene = _Scene();
    await scene.pump(tester);
    scene.app.navigator.uncover();
    await _pass(tester);
    await tester.tap(find.bySemanticsLabel('Mute'));
    await tester.pumpAndSettle();
    expect(_inStrip(find.text('Muted')), findsOneWidget);
    expect(scene.app.speech.isListening, isFalse);
    expect(tester.binding.hasScheduledFrame, isFalse, reason: 'nothing moves');
    await tester.tap(find.bySemanticsLabel('Unmute'));
    await _pass(tester);
    expect(scene.app.speech.isListening, isTrue);

    await scene.app.speech.interrupt(SpeechBreak.interrupted);
    await tester.pumpAndSettle();
    expect(_inStrip(find.text('Paused')), findsOneWidget);
    expect(find.bySemanticsLabel('Mute'), findsNothing);
    await tester.tap(find.bySemanticsLabel('Resume'));
    await _pass(tester);
    expect(scene.app.speech.isListening, isTrue);
  });

  testWidgets('pages keep clear of it, and none moves behind the talk', (
    tester,
  ) async {
    final scene = _Scene();
    await scene.pump(tester, isTalking: false);
    final page = find.byType(FcTranscript);
    double top() => MediaQuery.paddingOf(tester.element(page)).top;
    final before = top();
    scene.app.navigator.cover(TalkCover(scene.chat.ref));
    await tester.pump();
    expect(top(), before);
    await _pass(tester);
    await tester.tap(find.bySemanticsLabel('Minimize'));
    await _pass(tester);
    final strip = tester.getRect(_strip);
    expect(strip.top, greaterThanOrEqualTo(48), reason: 'the status bar');
    expect(top(), before + strip.height);
    await tester.tap(_strip);
    await tester.pump();
    expect(top(), before + strip.height);
    await _pass(tester);
    // On its own page nothing is kept free.
    final arrow = tester.getRect(find.bySemanticsLabel('Minimize'));
    expect(arrow.top, lessThan(strip.bottom));
    await tester.tap(find.bySemanticsLabel('End'));
    await tester.pumpAndSettle();
    expect(top(), before);
  });

  testWidgets('is not there in front of the locked app', (tester) async {
    final scene = _Scene();
    await scene.pump(tester, hasDoor: true);
    scene.app.navigator.uncover();
    await _pass(tester);
    scene.app.preferences.isLocked.value = true;
    scene.app.owner
      ..person = null
      ..away = const Duration(minutes: 1);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await _pass(tester);
    expect(_strip.hitTestable(), findsNothing);
    expect(find.bySemanticsLabel('End'), findsNothing);
    expect(scene.app.speech.isListening, isFalse);
    scene.app.owner.answer(NativeUnlock.yes);
    await _pass(tester);
    expect(_strip.hitTestable(), findsOneWidget);
    expect(scene.app.speech.isListening, isTrue);
  });

  testWidgets('ends with the machine', (tester) async {
    final app = TestApp();
    final studio = FakeMachine(id: 'studio', name: 'Studio Mac');
    app.fleet.add(studio);
    final chat = studio.addChat(title: 'Trip');
    await app.pump(
      tester,
      at: Place(covers: [TalkCover(chat.ref)]),
      settle: false,
    );
    app.navigator.uncover();
    await _pass(tester);
    expect(_strip, findsOneWidget);
    await app.fleet.remove('studio');
    await tester.pumpAndSettle();
    expect(_strip, findsNothing);
    expect(app.speech.isListening, isFalse);
  });

  testWidgets('says so when the live call did not work', (tester) async {
    final scene = _Scene(isLive: true);
    await scene.pump(tester);
    final call = scene.app.thisPhone.voiceCalls.held.single
      ..emit(CallSound(Uint8List(480)));
    await _pass(tester);
    scene.app.navigator.uncover();
    await _pass(tester);
    expect(_inStrip(find.text('Speaking')), findsOneWidget);
    call.finish(const Trouble(TroubleKind.unreachable));
    await _pass(tester);
    expect(_inStrip(find.text('The call was cut off')), findsOneWidget);
    scene.app.thisPhone.voiceCalls.trouble = const Trouble(TroubleKind.busy);
    await tester.tap(find.bySemanticsLabel('Resume'));
    await _pass(tester);
    expect(find.textContaining('did not work'), findsOneWidget);
    expect(scene.app.speech.isListening, isTrue);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('the keyboard reaches it', (tester) async {
    final scene = _Scene();
    await scene.pump(tester);
    scene.app.navigator.go(Destination.routines);
    await _pass(tester);
    var isReached = false;
    for (var i = 0; i < 40 && !isReached; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus?.context;
      isReached = focused?.findAncestorWidgetOfExactType<FcCallStrip>() != null;
    }
    expect(isReached, isTrue);
    await _pass(tester);
  });

  for (final look in [AppLooks.glass, AppLooks.material]) {
    testWidgets('everybody can use it, ${look.name}', (tester) async {
      final semantics = tester.ensureSemantics();
      final scene = _Scene();
      await scene.pump(tester, look: look);
      scene.app.navigator.uncover();
      await _pass(tester);
      expect(
        find.bySemanticsLabel(RegExp('Talking with .*\nListening')),
        findsOneWidget,
      );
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
