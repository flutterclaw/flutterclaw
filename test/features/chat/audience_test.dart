import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

const _ana = MessengerChat(channel: 'whatsapp', name: 'Ana');
const _here = 'Answer only here';
const _there = 'Answer also to \u2068Ana\u2069 on WhatsApp';

/// A chat of the agent with somebody in a messenger, in which the owner writes.
void main() {
  late TestApp app;
  late FakeChat chat;
  setUp(() {
    app = TestApp()..fillWithSamples();
    chat = app.machine.addChat(
      chatId: 'whatsapp-ana',
      title: 'Ana',
      origin: ChatOrigin.channel,
      channel: 'whatsapp',
      items: const [
        UserMessage(id: 'q', text: 'Are you open today?', author: 'Ana'),
        AgentReply(id: 'a', text: 'Yes, until six.'),
      ],
    )..update(messenger: _ana);
  });

  Future<void> open(WidgetTester tester, [FcLook look = AppLooks.material]) =>
      app.pump(tester, at: chatAt(chat.ref), look: look);

  Future<void> choose(WidgetTester tester, String from, String to) async {
    await tester.tap(find.text(from));
    await tester.pumpAndSettle();
    await tester.tap(find.text(to).last);
    await tester.pumpAndSettle();
  }

  testWidgets('the answer stays here until the owner chooses', (tester) async {
    await open(tester);
    expect(find.text(_here), findsOneWidget);
    await tester.write('Who is she?');
    await tester.pumpAndSettle();
    expect(chat.sent.single.isShared, isFalse);

    await choose(tester, _here, _there);
    expect(find.text(_there), findsOneWidget);
    await tester.play(const Duration(seconds: 1));
    await tester.write('Greet her');
    await tester.pumpAndSettle();
    expect(chat.sent.last.isShared, isTrue);

    await choose(tester, _there, _here);
    await tester.play(const Duration(seconds: 1));
    await tester.write('And thank you');
    await tester.pumpAndSettle();
    expect(chat.sent.last.isShared, isFalse);
  });

  testWidgets('what is not written there is never sent on', (tester) async {
    chat
      ..update(isShared: true)
      ..scripts = const [];
    await open(tester);
    chat.add(const AgentReply(id: 'cut', text: 'It goes', end: ReplyEnd.cut));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(chat.sent.single.isShared, isFalse);
  });

  testWidgets('while the agent works a message waits for its own answer', (
    tester,
  ) async {
    chat.update(isRunning: true, runningSince: DateTime.now());
    await open(tester);
    await tester.enterText(field(), 'What do you think?');
    await tester.play(const Duration(seconds: 1));
    await tester.tap(find.bySemanticsLabel('Send').first);
    await tester.play(const Duration(seconds: 1));
    expect(chat.items.whereType<UserMessage>().last.send, isA<Queued>());
  });

  testWidgets('other chats have nothing to choose', (tester) async {
    await app.pump(
      tester,
      at: chatAt(app.chatNamed('Trip to Lisbon').ref),
      look: AppLooks.material,
    );
    expect(find.text(_here), findsNothing);
  });

  for (final (state, words) in [
    (UndeliveredState.failed, 'Not sent to WhatsApp: Blocked'),
    (UndeliveredState.waiting, 'Not sent yet: WhatsApp is not connected'),
    (UndeliveredState.unknown, 'May not have arrived on WhatsApp'),
  ]) {
    testWidgets('an answer that is not there says so: ${state.name}', (
      tester,
    ) async {
      chat.add(
        AgentReply(
          id: 'late',
          text: 'Good morning, Ana.',
          delivery: Undelivered(
            channel: 'whatsapp',
            state: state,
            reason: state == UndeliveredState.failed ? 'Blocked' : null,
          ),
        ),
      );
      await open(tester);
      expect(find.textContaining(words), findsOneWidget);
    });
  }

  for (final look in [...smallLooks, AppLooks.smallest]) {
    testWidgets('looks, ${look.name}', (tester) async {
      chat.add(
        const AgentReply(
          id: 'late',
          text: 'Good morning, Ana.',
          delivery: Undelivered(
            channel: 'whatsapp',
            state: UndeliveredState.failed,
            reason: 'The other side has blocked this number',
          ),
        ),
      );
      await app.pump(tester, at: chatAt(chat.ref), look: look, picture: true);
      await tester.shoot('chat/audience here ${look.name}');
      await tester.tap(find.text(_here));
      await tester.pumpAndSettle();
      await tester.shoot('chat/audience menu ${look.name}');
      await tester.tap(find.text(_there).last);
      await tester.pumpAndSettle();
      await tester.enterText(field(), 'Tell her I am on my way.');
      await tester.pumpAndSettle();
      await tester.shoot('chat/audience there ${look.name}');
      expect(tester.takeException(), isNull);
    });
  }
}
