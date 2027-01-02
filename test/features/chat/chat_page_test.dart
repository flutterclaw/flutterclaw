import 'dart:async';
import 'dart:convert';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/local/this_phone.dart' show AgentDocument;

import 'support.dart';

void main() {
  late TestApp app;
  setUp(() => app = TestApp()..fillWithSamples());

  Future<FakeChat> openNew(WidgetTester tester) async {
    final ref = newChat();
    await app.pump(tester, at: chatAt(ref), look: AppLooks.material);
    return app.machine.chatAt(ref);
  }

  testWidgets('who answers is said before the machine has told its models', (
    tester,
  ) async {
    app.machine.models.menu.value = const ModelMenu();
    await openNew(tester);
    expect(find.textContaining('answers with claude-sonnet-5-6'), findsOne);
  });

  testWidgets('a whole turn, from the greeting to the answer', (tester) async {
    final chat = await openNew(tester);
    chat.scripts = [
      [
        const Think('They want to know the weather.'),
        const UseTool('web_search', arguments: {'query': 'weather lisbon'}),
        const Answer('It is **sunny** in Lisbon.'),
      ],
    ];
    expect(find.text('Good morning'), findsOneWidget);
    await tester.write('How is the weather?');
    expect(find.text('Good morning'), findsNothing);
    expect(find.text('How is the weather?'), findsOneWidget);
    await tester.play(const Duration(milliseconds: 700));
    expect(find.textContaining('Searching'), findsWidgets);
    await tester.play(const Duration(seconds: 3));
    expect(
      find.textContaining('It is sunny in Lisbon.', findRichText: true),
      findsOneWidget,
    );
    expect(chat.sent.single.text, 'How is the weather?');
    // The chat has a name now, and the page is still the same one.
    expect(chat.ref.isUnborn, isFalse);
    expect(app.navigator.place.trailOf(Destination.chats), [
      ChatSpot(chat.ref),
    ]);
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('an answer from another device closes the card', (tester) async {
    final chat = app.chatNamed('Trip to Lisbon');
    final ask = ApprovalAsk(id: 'mail', chat: chat.ref, action: 'Send it');
    chat.add(AskItem(id: ask.id, ask: ask));
    await app.pump(tester, at: chatAt(chat.ref));
    expect(find.text('Allow once'), findsOneWidget);
    chat.settle(ask, choice: ApprovalChoice.once, by: 'Studio Mac');
    await tester.pumpAndSettle();
    expect(find.text('Allow once'), findsNothing);
    expect(find.textContaining('Studio Mac'), findsOneWidget);
  });

  testWidgets('stays where the reader is while an answer grows', (
    tester,
  ) async {
    final chat = app.chatNamed('Trip to Lisbon')..pace = Duration.zero;
    await app.pump(tester, at: chatAt(chat.ref));
    await tester.drag(find.byType(FcTranscript), const Offset(0, 500));
    await tester.pumpAndSettle();
    final live = LiveText('Beginning');
    chat
      ..update(isRunning: true)
      ..add(AgentReply(id: 'live', live: live));
    await tester.pump();
    final mark = find.byType(FcWork).first;
    final before = tester.getTopLeft(mark);
    for (var i = 0; i < 30; i++) {
      live.add('More words that make the answer longer. ');
      await tester.pump(const Duration(milliseconds: 120));
    }
    expect(tester.getTopLeft(mark), before);
    expect(find.text('1 new message'), findsOneWidget);
    live.finish();
    await tester.pumpAndSettle();
  });

  testWidgets('keeps the page when the chat is renamed during an answer', (
    tester,
  ) async {
    final chat = app.chatNamed('Trip to Lisbon');
    await app.pump(tester, at: chatAt(chat.ref));
    await tester.enterText(field(), 'My next words');
    final live = LiveText('One');
    chat
      ..add(AgentReply(id: 'live', live: live))
      ..update(isRunning: true, title: 'Lisbon in May');
    await tester.pump();
    live.add(' two');
    chat.update(title: 'Lisbon in June');
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.textContaining('One two', findRichText: true), findsOneWidget);
    expect(find.text('My next words'), findsOneWidget);
    chat.update(isRunning: false);
    live.finish();
    await tester.pumpAndSettle();
  });

  // The machine gives a new chat its name while the page is on the screen. The
  // page took itself for one that nobody looks at, until the user came back.
  testWidgets('words go on arriving in a chat that has just got its name', (
    tester,
  ) async {
    final chat = await openNew(tester);
    chat.scripts = const [[]];
    expect(chat.isVisible, isTrue);
    await tester.write('Count slowly');
    expect(chat.ref.isUnborn, isFalse);
    final live = LiveText('number 1, ');
    chat
      ..update(isRunning: true)
      ..add(AgentReply(id: 'live', live: live));
    await tester.play(const Duration(milliseconds: 300));
    for (var i = 2; i <= 5; i++) {
      live.add('number $i, ');
      await tester.play(const Duration(milliseconds: 200));
    }
    expect(find.textContaining('number 5', findRichText: true), findsOneWidget);
    expect(chat.isVisible, isTrue);
    live.finish();
    chat.update(isRunning: false);
    await tester.pumpAndSettle();
  });

  testWidgets('tells the machine whether the user looks at it', (tester) async {
    final chat = app.chatNamed('Trip to Lisbon');
    await app.pump(tester, at: chatAt(chat.ref));
    expect(chat.isVisible, isTrue);
    app.navigator.select(Destination.agents);
    await tester.pumpAndSettle();
    expect(chat.isVisible, isFalse);
    app.navigator.select(Destination.chats);
    await tester.pumpAndSettle();
    expect(chat.isVisible, isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(chat.isVisible, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(chat.isVisible, isTrue);
  });

  testWidgets('words go on arriving next to another app that is in use', (
    tester,
  ) async {
    final chat = app.chatNamed('Trip to Lisbon');
    final live = LiveText('One');
    chat
      ..update(isRunning: true)
      ..add(AgentReply(id: 'live', live: live));
    await app.pump(tester, at: chatAt(chat.ref));
    void become(AppLifecycleState state) =>
        tester.binding.handleAppLifecycleStateChanged(state);

    become(AppLifecycleState.inactive);
    live.add(' two');
    await tester.play(const Duration(milliseconds: 200));
    expect(find.textContaining('One two', findRichText: true), findsOneWidget);
    // Nothing is drawn while nobody can see it, and nothing is lost.
    become(AppLifecycleState.hidden);
    live.add(' three');
    await tester.pump(const Duration(milliseconds: 200));
    become(AppLifecycleState.inactive);
    become(AppLifecycleState.resumed);
    await tester.play(const Duration(milliseconds: 200));
    expect(
      find.textContaining('One two three', findRichText: true),
      findsOneWidget,
    );
    live.finish();
    chat.update(isRunning: false);
    await tester.pumpAndSettle();
  });

  testWidgets('a chat that only can be read has no message field', (
    tester,
  ) async {
    await app.pump(tester, at: chatAt(app.chatNamed('Ben').ref));
    expect(find.byType(FcComposer), findsNothing);
    expect(find.textContaining('Telegram'), findsWidgets);
  });

  testWidgets('a machine may write its notices in Markdown', (tester) async {
    final chat = app.chatNamed('Trip to Lisbon')
      ..add(
        const ChatNotice(
          id: 'note',
          kind: NoticeKind.message,
          text: 'Uses **night_mode** from now on.',
        ),
      );
    await app.pump(tester, at: chatAt(chat.ref));
    expect(
      find.textContaining('Uses night_mode from now on.', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('goes on elsewhere from the last thing that was said', (
    tester,
  ) async {
    final chat = app.chatNamed('Ben');
    final said = chat.items.lastWhere(
      (item) => item is UserMessage || item is AgentReply,
    );
    chat.add(const ChatNotice(id: 'note', kind: NoticeKind.compacted));
    await app.pump(tester, at: chatAt(chat.ref));
    await tester.tap(find.text('Continue in a new chat'));
    await tester.pumpAndSettle();
    expect(chat.calls.single, 'branch ${said.id}');
  });

  testWidgets('shows the beginning of a file that turns out to be long', (
    tester,
  ) async {
    final chat = app.chatNamed('Trip to Lisbon')
      ..add(
        AgentReply(
          id: 'log',
          files: [
            FakeFile(
              id: 'build',
              name: 'build.log',
              mimeType: 'text/plain',
              bytes: utf8.encode('One more line of the log\n' * 30000),
            ),
          ],
        ),
      );
    await app.pump(tester, at: chatAt(chat.ref));
    await tester.tap(find.text('build.log'));
    await tester.pumpAndSettle();
    expect(find.textContaining('This is the beginning'), findsOneWidget);
    expect(find.text('Show all'), findsOneWidget);
  });

  testWidgets('offers the only thing that helps after a failure', (
    tester,
  ) async {
    final chat = app.chatNamed('Trip to Lisbon')
      ..add(failure(FailureKind.accountRefused));
    await app.pump(tester, at: chatAt(chat.ref));
    await tester.tap(find.text('Open account'));
    await tester.pumpAndSettle();
    expect(
      app.navigator.place.covers.single,
      const SettingsCover([AccountsSpot(), AccountSpot('anthropic')]),
    );
  });

  testWidgets('says when older messages did not arrive', (tester) async {
    final chat = app.chatNamed('Trip to Lisbon');
    chat
      ..show(
        Timeline(
          items: chat.items.take(2).toList(),
          hasOlder: true,
          state: TimelineState.current,
        ),
      )
      ..older.add(const [UserMessage(id: 'old', text: 'Long ago')])
      ..olderTrouble = const Trouble(TroubleKind.unreachable);
    await app.pump(tester, at: chatAt(chat.ref));
    expect(find.text('Older messages could not be loaded.'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Long ago'), findsOneWidget);
  });

  testWidgets('an idea does not take away what is written', (tester) async {
    await app.pump(tester, at: chatAt(newChat()));
    await tester.enterText(field(), 'to water the plants');
    await tester.pump();
    await tester.tap(find.text('Remind me'));
    await tester.pumpAndSettle();
    expect(tester.written, 'Remind me to water the plants');
    await tester.tap(find.text('Remind me'));
    await tester.pumpAndSettle();
    expect(tester.written, 'Remind me to water the plants');
  });

  testWidgets('links work in what is said between two steps', (tester) async {
    final chat = app.chatNamed('Trip to Lisbon')
      ..add(
        const Work(
          id: 'w',
          duration: Duration(seconds: 3),
          entries: [
            Interim(id: 'i', text: '[tram](https://example.org/tram)'),
            ToolStep(id: 's', tool: 'web_search'),
          ],
        ),
      );
    await app.pump(tester, at: chatAt(chat.ref));
    await tester.tap(find.textContaining('Worked for').last);
    await tester.pumpAndSettle();
    await tester.tapOnText(find.textRange.ofSubstring('tram').last);
    await tester.pumpAndSettle();
    expect(app.outside.calls.last, contains('example.org/tram'));
  });

  testWidgets('asks for the rest of an output when its step is opened', (
    tester,
  ) async {
    ToolStep step(String id, {required bool isCut}) => ToolStep(
      id: id,
      tool: 'terminal',
      arguments: {'command': 'run $id'},
      output: 'What $id says',
      isOutputCut: isCut,
    );
    final chat = app.chatNamed('Trip to Lisbon')
      ..show(
        Timeline(
          state: TimelineState.current,
          items: [
            Work(
              id: 'w',
              duration: const Duration(seconds: 3),
              entries: [step('short', isCut: false), step('long', isCut: true)],
            ),
            const AgentReply(id: 'r', text: 'There it is.'),
          ],
        ),
      );
    await app.pump(tester, at: chatAt(chat.ref));
    await tester.tap(find.textContaining('Worked for').last);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('run short').last);
    await tester.pumpAndSettle();
    expect(chat.calls, isNot(contains('readOutput long')));
    await tester.tap(find.textContaining('run long').last);
    await tester.pumpAndSettle();
    expect(chat.calls.where((call) => call.startsWith('readOutput')), [
      'readOutput long',
    ]);
  });

  testWidgets('an answer can be reported by mail, all of which is shown', (
    tester,
  ) async {
    final chat = app.chatNamed('Ben')
      ..add(
        const AgentReply(id: 'bad', text: 'Rude & “odd”.', model: 'some-model'),
      );
    await app.pump(tester, at: chatAt(chat.ref));
    final report = tester
        .widgetList<FcReply>(find.byType(FcReply))
        .singleWhere((reply) => reply.text?.startsWith('Rude') ?? false)
        .actions
        .singleWhere((action) => action.label == 'Report this answer');
    report.onSelected!();
    await tester.pumpAndSettle();
    final mail = Uri.parse(app.outside.calls.single.substring(5));
    expect(mail.scheme, 'mailto');
    expect(mail.path, 'contact@flutterclaw.ai');
    expect(mail.query, isNot(contains('+')));
    expect(mail.queryParameters['body'], 'Model: some-model\n\nRude & “odd”.');
  });

  testWidgets('leaves apps alone that a link could set off', (tester) async {
    app
        .chatNamed('Trip to Lisbon')
        .show(
          const Timeline(
            state: TimelineState.current,
            items: [
              AgentReply(
                id: 'links',
                text:
                    '[Run it](intent://scan/#Intent;end)\n\n'
                    '[Half](notes/50%.md)\n\n[Mail](mailto:ana@example.org)',
              ),
            ],
          ),
        );
    await app.pump(tester, at: chatAt(app.chatNamed('Trip to Lisbon').ref));
    await tester.tapOnText(find.textRange.ofSubstring('Run it'));
    await tester.pumpAndSettle();
    expect(app.outside.calls, isEmpty);
    await tester.tapOnText(find.textRange.ofSubstring('Mail'));
    await tester.pumpAndSettle();
    expect(app.outside.calls.single, contains('mailto'));
    await tester.tapOnText(find.textRange.ofSubstring('Half'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('opens a file whose name is written in an old encoding', (
    tester,
  ) async {
    final chat = app.chatNamed('Trip to Lisbon')
      ..show(
        const Timeline(
          state: TimelineState.current,
          items: [AgentReply(id: 'link', text: '[Plan](notes/a%F1o.md)')],
        ),
      );
    await app.pump(tester, at: chatAt(chat.ref));
    await tester.tapOnText(find.textRange.ofSubstring('Plan'));
    await tester.pumpAndSettle();
    expect(
      app.navigator.place.trailOf(Destination.chats).last,
      FileSpot('phone', chat.ref.agentId, 'notes/año.md'),
    );
  });

  testWidgets('falls silent when the user leaves', (tester) async {
    app.speech.reading = Completer();
    await app.pump(tester, at: chatAt(app.chatNamed('Trip to Lisbon').ref));
    await tester.tap(find.byTooltip('Read aloud').last);
    await tester.pump();
    expect(app.speech.isSpeaking.value, isTrue);
    app.navigator.go(Destination.chats);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(app.speech.isSpeaking.value, isFalse);
  });

  testWidgets('a machine at another address keeps the chat open', (
    tester,
  ) async {
    final chat = app.studio.addChat(chatId: 'moved', title: 'Before');
    await app.pump(tester, at: chatAt(chat.ref), look: AppLooks.material);
    await tester.enterText(find.byType(EditableText).last, 'Half a thought');
    final successor = FakeMachine();
    final after = successor.addChat(chatId: 'moved', title: 'After');
    after.scripts = [
      [const Answer('From the new address.')],
    ];
    app.fleet.machines.value = [
      for (final machine in app.fleet.machines.value)
        machine.id == 'studio' ? successor : machine,
    ];
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Half a thought'), findsOneWidget);
    await tester.write('A whole thought');
    await tester.play(const Duration(seconds: 2));
    expect(after.sent.single.text, 'A whole thought');
    expect(chat.sent, isEmpty);
  });

  testWidgets('a new agent offers to get to know the user', (tester) async {
    final app = TestApp()..fillWithSamples();
    app.thisPhone.agents.remembered.remove(('default', AgentDocument.user));
    final ref = newChat();
    await app.pump(tester, at: chatAt(ref), look: AppLooks.material);
    await tester.shoot('chat/meet');
    await tester.tap(find.text('Get to know me'));
    await tester.pump();
    expect(
      app.machine.chatAt(ref).sent.single.text,
      allOf(startsWith('Get to know me.'), contains('memory')),
    );
    await tester.pumpAndSettle();
  });

  testWidgets('an agent that knows the user does not ask', (tester) async {
    final app = TestApp()..fillWithSamples();
    app.thisPhone.agents.remembered[('default', AgentDocument.user)] = [
      'Is called Ana',
    ];
    await app.pump(tester, at: chatAt(newChat()), look: AppLooks.material);
    expect(find.text('Get to know me'), findsNothing);
  });

  group('a reply to what a routine has written', () {
    ChatRef nextOf(FakeChat chat) => ChatRef(
      machineId: chat.ref.machineId,
      agentId: chat.ref.agentId,
      chatId: 'next',
    );
    List<Object> trail() => app.navigator.place.trailOf(Destination.chats);

    testWidgets('leads to the chat in which it is answered', (tester) async {
      final chat = app.chatNamed('Trip to Lisbon');
      final next = nextOf(chat);
      await app.pump(tester, at: chatAt(chat.ref), look: AppLooks.material);
      chat.update(continuesIn: next);
      await tester.play(const Duration(seconds: 1));
      expect(trail().last, ChatSpot(next));
      expect(tester.takeException(), isNull);
    });

    testWidgets('can be followed later as well', (tester) async {
      final chat = app.chatNamed('Trip to Lisbon');
      final next = nextOf(chat);
      chat
        ..update(continuesIn: next)
        ..add(
          ChatNotice(
            id: 'note',
            kind: NoticeKind.message,
            text: 'Continuing in a new chat',
            chatId: next.chatId,
          ),
        );
      await app.pump(tester, at: chatAt(chat.ref), look: AppLooks.material);
      await tester.play(const Duration(seconds: 1));
      expect(trail().last, ChatSpot(chat.ref));
      await tester.tap(find.text('The answer comes in a new chat'));
      await tester.play(const Duration(seconds: 1));
      expect(trail().last, ChatSpot(next));
    });
  });

  group('the user asks for another agent', () {
    testWidgets('and a new chat with it opens', (tester) async {
      final chat = app.chatNamed('Trip to Lisbon');
      await app.pump(tester, at: chatAt(chat.ref), look: AppLooks.material);
      final other = app.machine.agents.all.value.firstWhere(
        (agent) => agent.id != chat.ref.agentId,
      );
      app.thisPhone.agents.wishes.add((
        chatId: chat.ref.chatId,
        agentId: other.id,
      ));
      await tester.play(const Duration(seconds: 1));
      final spot =
          app.navigator.place.trailOf(Destination.chats).last as ChatSpot;
      expect(spot.chat.isUnborn, isTrue);
      expect(spot.chat.agentId, other.id);
    });

    testWidgets('in another chat, and this one stays', (tester) async {
      final chat = app.chatNamed('Trip to Lisbon');
      await app.pump(tester, at: chatAt(chat.ref), look: AppLooks.material);
      app.thisPhone.agents.wishes.add((
        chatId: 'elsewhere',
        agentId: app.machine.agents.all.value.last.id,
      ));
      await tester.play(const Duration(seconds: 1));
      expect(app.navigator.place.trailOf(Destination.chats), [
        ChatSpot(chat.ref),
      ]);
    });
  });
}
