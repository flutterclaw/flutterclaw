import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

/// What the user writes while the agent waits for an answer.
void main() {
  late TestApp app;
  late FakeChat chat;
  setUp(() {
    app = TestApp()..fillWithSamples();
    chat = app.chatNamed('Trip to Lisbon');
  });

  const wall = FakeFile(id: 'p', name: 'wall.png', mimeType: 'image/png');
  const when = Question(id: 'when', text: 'Which day?');
  const many = Question(
    id: 'many',
    text: 'For how many?',
    choices: [
      QuestionChoice(value: 'One'),
      QuestionChoice(value: 'Two'),
    ],
  );

  QuestionAsk ask(WidgetTester tester, List<Question> questions) {
    final ask = QuestionAsk(id: 'q', chat: chat.ref, questions: questions);
    chat.add(AskItem(id: ask.id, ask: ask));
    return ask;
  }

  AskState stateOf(QuestionAsk ask) =>
      chat.items.whereType<AskItem>().firstWhere((i) => i.id == ask.id).state;

  Map<String, List<String>>? answersOf(QuestionAsk ask) =>
      (stateOf(ask) as AskAnswered).answers;

  /// With a photo in the message field.
  Future<void> openWithPhoto(WidgetTester tester) async {
    chat.saveDraft(const ChatMessage(files: [wall]));
    await app.pump(tester, at: chatAt(chat.ref));
  }

  /// The calls that matter here, in their order.
  List<String> calls() => [
    for (final call in chat.calls)
      if (call == 'answer' || call == 'send') call,
  ];

  testWidgets('a photo takes the place of the answer', (tester) async {
    final question = ask(tester, const [when]);
    await openWithPhoto(tester);
    await tester.write('This one');
    await tester.pumpAndSettle();
    expect(calls(), ['answer', 'send']);
    expect(answersOf(question), isNull);
    expect(chat.sent.single.text, 'This one');
    expect(chat.sent.single.files, [wall]);
    expect(chat.draft.value.isEmpty, isTrue);
    expect(tester.written, isEmpty);
  });

  testWidgets('words take the place of a card with several questions', (
    tester,
  ) async {
    final question = ask(tester, const [when, many]);
    await app.pump(tester, at: chatAt(chat.ref));
    await tester.write('Tuesday, for two people');
    await tester.pumpAndSettle();
    expect(calls(), ['answer', 'send']);
    expect(answersOf(question), isNull);
    expect(chat.sent.single.text, 'Tuesday, for two people');
  });

  testWidgets('words go with what was chosen on the card', (tester) async {
    final question = ask(tester, const [when, many]);
    await app.pump(tester, at: chatAt(chat.ref));
    await tester.tap(find.text('Two'));
    await tester.pumpAndSettle();
    await tester.write('Tuesday');
    await tester.pumpAndSettle();
    expect(answersOf(question), {
      'when': ['Tuesday'],
      'many': ['Two'],
    });
    expect(chat.sent, isEmpty);
  });

  testWidgets('a machine that does not take a part of the answers gets the '
      'message', (tester) async {
    final question = ask(tester, const [
      when,
      many,
      Question(id: 'where', text: 'Where?'),
    ]);
    await app.pump(tester, at: chatAt(chat.ref));
    await tester.tap(find.text('Two'));
    await tester.pumpAndSettle();
    chat.nextTrouble = const Trouble(TroubleKind.notAllowed);
    await tester.write('Tuesday');
    await tester.pumpAndSettle();
    expect(calls(), ['answer', 'answer', 'send']);
    expect(answersOf(question), isNull);
    expect(chat.sent.single.text, 'Tuesday');
  });

  testWidgets('a question without room for words is skipped', (tester) async {
    final question = ask(tester, [
      Question(
        id: 'many',
        text: many.text,
        choices: many.choices,
        allowsOther: false,
      ),
    ]);
    await app.pump(tester, at: chatAt(chat.ref));
    await tester.write('Ask me later');
    await tester.pumpAndSettle();
    expect(answersOf(question), isNull);
    expect(chat.sent.single.text, 'Ask me later');
  });

  testWidgets('a password and a permission wait for their own answer', (
    tester,
  ) async {
    final secret = ask(tester, const [
      Question(id: 's', text: 'The password?', isSecret: true),
    ]);
    final permission = ApprovalAsk(id: 'a', chat: chat.ref, action: 'ls');
    chat.add(AskItem(id: permission.id, ask: permission));
    await openWithPhoto(tester);
    await tester.write('Look');
    await tester.pumpAndSettle();
    expect(calls(), ['send']);
    expect(stateOf(secret), isA<AskOpen>());
  });

  testWidgets('what is asked beside the chat leaves the card', (tester) async {
    final question = ask(tester, const [when]);
    await openWithPhoto(tester);
    await tester.write('/btw what is this?');
    await tester.pumpAndSettle();
    expect(calls(), ['send']);
    expect(stateOf(question), isA<AskOpen>());
  });

  testWidgets('without the machine the message waits and the card stays', (
    tester,
  ) async {
    final question = ask(tester, const [when]);
    await openWithPhoto(tester);
    chat.nextTrouble = const Trouble(TroubleKind.unreachable);
    await tester.write('This one');
    await tester.pumpAndSettle();
    expect(stateOf(question), isA<AskOpen>());
    expect(chat.sent, hasLength(1));
    expect(tester.written, isEmpty);
  });

  group('while the machine hears that the question is skipped', () {
    late Completer<void> heard;

    Future<void> sendPhoto(WidgetTester tester) async {
      ask(tester, const [when]);
      await openWithPhoto(tester);
      chat.delay = (heard = Completer()).future;
      await tester.write('This one');
      await tester.play(const Duration(seconds: 1));
    }

    testWidgets('the message is kept as the draft', (tester) async {
      await sendPhoto(tester);
      expect(chat.sent, isEmpty);
      expect(tester.written, isEmpty);
      expect(chat.draft.value.text, 'This one');
      expect(chat.draft.value.files, [wall]);
      await tester.enterText(field(), 'And');
      await tester.play(const Duration(seconds: 1));
      expect(chat.draft.value.text, 'This one\n\nAnd');
      heard.complete();
      await tester.pumpAndSettle();
      expect(chat.sent.single.text, 'This one');
      expect(chat.draft.value.text, 'And');
      expect(chat.draft.value.files, isEmpty);
      expect(tester.written, 'And');
    });

    testWidgets('a second message does not overtake it', (tester) async {
      await sendPhoto(tester);
      await tester.write('On the left');
      await tester.pumpAndSettle();
      expect(
        [for (final said in chat.sent) said.text],
        ['This one', 'On the left'],
      );
      heard.complete();
      await tester.pumpAndSettle();
      expect(chat.sent, hasLength(2));
    });

    testWidgets('a connection that hangs does not hide it', (tester) async {
      await sendPhoto(tester);
      await tester.play(const Duration(seconds: 5));
      expect(chat.sent, hasLength(1));
      heard.complete();
      await tester.pumpAndSettle();
      expect(chat.sent, hasLength(1));
    });

    testWidgets('leaving the chat does not stop it', (tester) async {
      await sendPhoto(tester);
      app.navigator.go(Destination.chats, const []);
      await tester.play(const Duration(milliseconds: 700));
      expect(chat.draft.value.isEmpty, isTrue);
      heard.complete();
      await tester.pumpAndSettle();
      expect(chat.sent.single.text, 'This one');
      expect(chat.draft.value.isEmpty, isTrue);
    });
  });
}
