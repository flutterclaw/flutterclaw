import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

/// A new agent of the phone and the empty chat with it.
void main() {
  late TestApp app;
  late ChatRef unborn;

  setUp(() {
    app = TestApp()..fillWithSamples();
    app.thisPhone.agents.all.value = [agentNamed('Molty', isNew: true)];
    unborn = newChat();
  });

  /// The agent says hello in a chat of its own, as the phone does it.
  void greets() => app.thisPhone.agents.onFirstConversation = (agentId) {
    app.machine.addChat(
      agentId: agentId,
      chatId: 'first',
      items: [
        const AgentReply(
          id: 'hello',
          text: 'Hello, I am Molty. And who are you?',
        ),
      ],
    );
    app.thisPhone.agents.all.value = [agentNamed('Molty')];
    return 'first';
  };

  final greeting = find.textContaining('And who are you?', findRichText: true);

  Iterable<String> beginnings() => app.thisPhone.calls.where(
    (call) => call.startsWith('first conversation'),
  );

  Future<void> open(WidgetTester tester, {FcLook look = AppLooks.material}) =>
      app.pump(tester, at: chatAt(unborn), look: look);

  testWidgets('a new agent speaks first', (tester) async {
    greets();
    await open(tester);
    await tester.pumpAndSettle();
    expect(greeting, findsOne);
    expect(find.text('Get to know me'), findsNothing);
    expect(app.navigator.place.trailOf(Destination.chats), [
      const ChatSpot(
        ChatRef(machineId: 'phone', agentId: 'default', chatId: 'first'),
      ),
    ]);
    expect(beginnings(), hasLength(1));

    await tester.write('I am Ana');
    await tester.pumpAndSettle();
    expect(
      app.machine.openChat('default', 'first').sent.single.text,
      'I am Ana',
    );
  });

  testWidgets('what the user has begun to write meanwhile stays', (
    tester,
  ) async {
    greets();
    final wait = Completer<void>();
    app.thisPhone.delay = wait.future;
    await open(tester);
    await tester.play(const Duration(seconds: 1));
    expect(find.byType(FcSuggestions), findsNothing);
    // The name of a model tells somebody nothing who is new here.
    expect(find.text('Molty wants to get to know you'), findsOne);
    expect(find.textContaining('answers with'), findsNothing);
    await tester.enterText(field(), 'Before we');
    wait.complete();
    await tester.pumpAndSettle();
    expect(greeting, findsOne);
    expect(tester.written, 'Before we');
    expect(
      tester.widget<EditableText>(field()).focusNode.hasFocus,
      isTrue,
      reason: 'The keyboard stays.',
    );
    expect(app.machine.chatAt(unborn).draft.value.isEmpty, isTrue);
  });

  testWidgets('a user who is faster keeps the chat', (tester) async {
    greets();
    final wait = Completer<void>();
    app.thisPhone.delay = wait.future;
    await open(tester);
    await tester.play(const Duration(seconds: 1));
    await tester.write('What is the capital of France?');
    wait.complete();
    await tester.pumpAndSettle();
    expect(find.text('What is the capital of France?'), findsOne);
    expect(greeting, findsNothing);
  });

  testWidgets('without an account that answers there are ideas', (
    tester,
  ) async {
    await open(tester);
    await tester.pumpAndSettle();
    expect(beginnings(), hasLength(1));
    expect(find.text('Good morning'), findsOne);
    expect(find.byType(FcSuggestions), findsOne);
    expect(find.text('How would you like to begin?'), findsNothing);
  });

  testWidgets('nobody who has written before is greeted', (tester) async {
    greets();
    app.thisPhone.agents.all.value = [agentNamed('Molty')];
    await open(tester);
    await tester.pumpAndSettle();
    expect(beginnings(), isEmpty);
    expect(find.text('Good morning'), findsOne);
  });

  testWidgets('not while something else covers the chat', (tester) async {
    greets();
    await app.pump(
      tester,
      at: Place(trails: chatAt(unborn).trails, covers: const [WelcomeCover()]),
      look: AppLooks.material,
    );
    await tester.pumpAndSettle();
    expect(beginnings(), isEmpty);
    app.navigator.uncover();
    await tester.pumpAndSettle();
    expect(greeting, findsOne);
  });

  group('With an account that can hold calls', () {
    setUp(() => app.thisPhone.voiceCalls.canHold = true);

    testWidgets('the user chooses to write', (tester) async {
      greets();
      await open(tester);
      await tester.pumpAndSettle();
      expect(beginnings(), isEmpty);
      expect(find.text('How would you like to begin?'), findsOne);
      expect(find.text('Molty wants to get to know you'), findsOne);
      await tester.tap(find.text('Write'));
      await tester.pumpAndSettle();
      expect(greeting, findsOne);
    });

    testWidgets('or to talk', (tester) async {
      await open(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Talk'));
      await tester.pump();
      expect(app.navigator.place.covers, [TalkCover(unborn)]);
      expect(beginnings(), isEmpty, reason: 'The call begins it.');
      await tester.play(const Duration(seconds: 1));
    });

    testWidgets('or simply writes something else', (tester) async {
      await open(tester);
      await tester.pumpAndSettle();
      await tester.write('What is the capital of France?');
      await tester.pumpAndSettle();
      expect(find.text('How would you like to begin?'), findsNothing);
      expect(beginnings(), isEmpty);
    });
  });

  for (final look in [...smallLooks, AppLooks.glassLargeText]) {
    testWidgets('the choice, ${look.name}', (tester) async {
      app.thisPhone.voiceCalls.canHold = true;
      await app.pump(tester, at: chatAt(unborn), look: look, picture: true);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.shoot('chat/first ${look.name}');
    });
  }
}
