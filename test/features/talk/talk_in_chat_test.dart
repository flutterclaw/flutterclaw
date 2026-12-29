import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/local/this_phone.dart' hide Live;

import '../../support/app_harness.dart';

/// A talk that goes on in small above the chat it belongs to.
final class _Scene {
  _Scene({this.isLive = false}) {
    app.fillWithSamples();
    app.thisPhone.voiceCalls.canHold = isLive;
    chat = app.machine.addChat(title: 'Trip')..pace = Duration.zero;
  }

  final bool isLive;
  final app = TestApp();
  late final FakeChat chat;

  FakeSpeech get speech => app.speech;

  Future<void> pump(
    WidgetTester tester, {
    FcLook look = AppLooks.material,
  }) async {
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
    );
    await _pass(tester);
    app.navigator.uncover();
    await _pass(tester);
  }

  Future<void> write(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(EditableText).last, text);
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Send'));
    await _pass(tester);
  }

  Future<void> emit(WidgetTester tester, List<CallEvent> events) async {
    events.forEach(app.thisPhone.voiceCalls.held.last.emit);
    await _pass(tester);
  }
}

/// The orb moves as long as somebody has the word, so nothing ever settles.
Future<void> _pass(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Finder _said(String text) => find.descendant(
  of: find.byType(FcUserBubble),
  matching: find.text(text, findRichText: true),
);

void main() {
  testWidgets('the words of both appear in the chat', (tester) async {
    final scene = _Scene()
      ..chat.scripts = [
        [const Answer('Two hours.')],
      ];
    await scene.pump(tester);
    scene.speech.listening!.text.value = 'How long';
    await _pass(tester);
    expect(_said('How long'), findsOneWidget);
    scene.speech.listening!.text.value = 'How long is it?';
    await _pass(tester);
    expect(_said('How long is it?'), findsOneWidget);
    await scene.speech.listening!.finish();
    await _pass(tester);
    expect(_said('How long is it?'), findsOneWidget);
    expect(find.text('Two hours.', findRichText: true), findsOneWidget);
    expect(scene.speech.said, ['Two hours.']);
  });

  testWidgets('those of a live call too, each once', (tester) async {
    final scene = _Scene(isLive: true);
    await scene.pump(tester);
    await scene.emit(tester, const [CallHeard(1, 'How long is it?')]);
    expect(_said('How long is it?'), findsOneWidget);
    // The agent writes it down.
    scene.chat.add(const UserMessage(id: 'q', text: 'How long is it?'));
    await _pass(tester);
    expect(_said('How long is it?'), findsOneWidget);
    // The same again is said again.
    await scene.emit(tester, const [
      CallSaid(1, 'Two hours.'),
      CallHeard(2, 'How long is it?'),
    ]);
    expect(_said('How long is it?'), findsNWidgets(2));
    await scene.emit(tester, const [CallSaid(2, 'Two hours.')]);
    expect(_said('How long is it?'), findsOneWidget);
  });

  testWidgets('a new chat becomes the one of the live call', (tester) async {
    final app = TestApp()..fillWithSamples();
    app.thisPhone.voiceCalls.canHold = true;
    app.machine.addChat(chatId: 'called');
    const asked = ChatRef(
      machineId: 'phone',
      agentId: 'default',
      chatId: 'new:1',
    );
    await app.pump(
      tester,
      at: const Place(
        trails: {
          Destination.chats: [ChatSpot(asked)],
        },
      ),
      look: AppLooks.material,
    );
    await tester.enterText(find.byType(EditableText).last, 'By the way');
    await tester.pump(const Duration(seconds: 1));
    app.navigator.cover(const TalkCover(asked));
    await _pass(tester);
    app.navigator.uncover();
    await _pass(tester);
    final spot = app.navigator.place.trailOf(Destination.chats).single;
    expect((spot as ChatSpot).chat.chatId, 'called');
    app.thisPhone.voiceCalls.held.last.emit(const CallHeard(1, 'How long?'));
    await _pass(tester);
    expect(_said('How long?'), findsOneWidget);
    expect(find.text('By the way'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('End'));
    await tester.pumpAndSettle();
  });

  testWidgets('another chat does not show them', (tester) async {
    final scene = _Scene();
    await scene.pump(tester);
    final other = scene.app.machine.addChat(title: 'Other');
    scene.app.navigator.go(Destination.chats, [ChatSpot(other.ref)]);
    await _pass(tester);
    scene.speech.listening!.text.value = 'How long';
    await _pass(tester);
    expect(_said('How long'), findsNothing);
    await scene.write(tester, 'Something else');
    expect(other.sent.single.text, 'Something else');
    expect(scene.speech.isListening, isTrue);
  });

  testWidgets('what is written is the next turn, and is answered aloud', (
    tester,
  ) async {
    final scene = _Scene()
      ..chat.scripts = [
        [const Answer('Six o’clock.')],
      ];
    await scene.pump(tester);
    await scene.write(tester, 'When does LH1172 leave?');
    expect(scene.chat.sent.single.text, 'When does LH1172 leave?');
    expect(scene.speech.said, ['Six o’clock.']);
    expect(scene.speech.isListening, isTrue, reason: 'the user has the word');
  });

  testWidgets('writing takes the word from the agent', (tester) async {
    final scene = _Scene()
      ..chat.scripts = [
        [const Answer('A long story.')],
        [const Answer('Six o’clock.')],
      ];
    await scene.pump(tester);
    scene.speech.reading = Completer();
    scene.speech.listening!.text.value = 'Tell me a story';
    await scene.speech.listening!.finish();
    await _pass(tester);
    expect(scene.speech.isSpeaking.value, isTrue);
    scene.speech.reading = null;
    await scene.write(tester, 'Rather: when does it leave?');
    expect(scene.speech.said.last, 'Six o’clock.');
  });

  testWidgets('a sentence goes on while the user writes', (tester) async {
    final scene = _Scene()..chat.scripts = [];
    await scene.pump(tester);
    scene.speech.listening!.text.value = 'And another';
    await _pass(tester);
    await scene.write(tester, 'LH1172');
    expect(scene.speech.isListening, isTrue);
    scene.speech.listening!.text.value = 'And another thing';
    await scene.speech.listening!.finish();
    await _pass(tester);
    expect(
      [for (final message in scene.chat.sent) message.text],
      ['LH1172', 'And another thing'],
    );
  });

  testWidgets('writing goes on after a rest', (tester) async {
    final scene = _Scene()
      ..chat.scripts = [
        [const Answer('Yes.')],
      ];
    await scene.pump(tester);
    await tester.pump(const Duration(seconds: 31));
    await _pass(tester);
    expect(find.text('Paused'), findsOneWidget);
    await scene.write(tester, 'Are you there?');
    expect(scene.speech.said, ['Yes.']);
    expect(scene.speech.isListening, isTrue);
  });

  for (final isLive in [false, true]) {
    testWidgets('the keyboard, a photo and the camera do not end it, '
        '${isLive ? 'live' : 'plain'}', (tester) async {
      const file = FakeFile(id: 'f', name: 'a.jpg', mimeType: 'image/jpeg');
      final scene = _Scene(isLive: isLive)
        ..app.outside.chosen = const [file]
        ..chat.scripts = [
          [const Answer('A cat.')],
        ];
      await scene.pump(tester);
      final field = find.byType(EditableText).last;
      await tester.tap(field);
      await _pass(tester);
      for (final choice in ['Camera', 'Photos']) {
        await tester.tap(find.bySemanticsLabel('Add photos, files and more'));
        await _pass(tester);
        await tester.tap(find.text(choice));
        // The camera of Android lies over the app.
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await _pass(tester);
      }
      expect(find.byType(FcCallStrip), findsOneWidget);
      if (isLive) {
        expect(scene.app.thisPhone.voiceCalls.held.single.isOver, isFalse);
      } else {
        expect(scene.speech.isListening, isTrue);
      }
      await scene.write(tester, 'What is this?');
      expect(scene.chat.sent.single.files, isNotEmpty);
      expect(find.byType(FcCallStrip), findsOneWidget);
    });
  }

  testWidgets('the microphone is not offered twice', (tester) async {
    final scene = _Scene();
    await scene.pump(tester);
    expect(find.bySemanticsLabel('Dictate'), findsNothing);
    // The other button opens the talk that goes on.
    await tester.tap(find.bySemanticsLabel('Talk'));
    await _pass(tester);
    expect(scene.app.navigator.place.covers, [TalkCover(scene.chat.ref)]);
    expect(scene.speech.isListening, isTrue);
    await tester.tap(find.bySemanticsLabel('End'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(EditableText).last);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Dictate'), findsOneWidget);
  });
}
