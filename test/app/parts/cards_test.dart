import 'dart:async';

import 'package:fc_core/fc_core.dart' show CancelToken;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/look/abilities.dart';
import 'package:flutterclaw/app/parts/ask_card.dart';
import 'package:flutterclaw/app/parts/lend_card.dart';
import 'package:flutterclaw/app/services/lending_desk.dart';

import '../../support/app_harness.dart';

const _chat = ChatRef(machineId: 'mac', agentId: 'vera', chatId: 'c1');

FakeMachine _mac() => FakeMachine(
  id: 'mac',
  name: 'Studio Mac',
  agents: const [
    AgentSummary(machineId: 'mac', id: 'vera', name: 'Vera', emoji: '🌿'),
  ],
);

Widget _page(List<Widget> cards) => FcPage(
  title: 'Cards',
  slivers: [
    SliverPadding(
      padding: const EdgeInsets.all(16),
      sliver: SliverList.separated(
        itemCount: cards.length,
        itemBuilder: (context, index) => cards[index],
        separatorBuilder: (context, index) => const SizedBox(height: 16),
      ),
    ),
  ],
);

final _asks = <Ask>[
  ApprovalAsk(
    id: 'a1',
    chat: _chat,
    subject: ApprovalSubject.command,
    toolName: 'terminal',
    action: 'rm -rf build && git push origin main',
    path: '~/projects/site',
    reason: shownText(
      'It deletes files and changes a remote repository.',
      (say) => say('This command rewrites the history of a remote repository.'),
    ),
    choices: const [
      ApprovalChoice.once,
      ApprovalChoice.always,
      ApprovalChoice.deny,
    ],
    alwaysCovers: 'git push *',
  ),
  const ApprovalAsk(
    id: 'a2',
    chat: _chat,
    subject: ApprovalSubject.message,
    toolName: 'send_message',
    action: "I'll be there at 7. Shall I bring something?",
    recipients: ['Ana · WhatsApp'],
    canBeUndone: false,
  ),
  ApprovalAsk(
    id: 'a3',
    chat: _chat,
    subject: ApprovalSubject.phone,
    toolName: 'calendar',
    toolAction: 'events',
    action: shownText(
      'Events from March 18 to March 25',
      (say) => say('See the events in your calendar'),
    ),
  ),
  const QuestionAsk(
    id: 'q1',
    chat: _chat,
    questions: [
      Question(
        id: 'where',
        text: 'Where should I put the backup?',
        choices: [
          QuestionChoice(value: 'On this computer'),
          QuestionChoice(value: 'In the cloud', detail: 'Costs 2 € a month'),
        ],
      ),
    ],
  ),
];

void main() {
  for (final look in [AppLooks.glass, AppLooks.materialDark]) {
    testWidgets('requests, ${look.name}', (tester) async {
      final mac = _mac();
      _asks.forEach(mac.addAsk);
      final app = TestApp(others: [mac]);
      await app.pump(
        tester,
        look: FcLook(
          look.language,
          size: Size(look.size.width, 1900),
          brightness: look.brightness,
        ),
        home: _page([for (final ask in _asks) AskCard(ask)]),
        picture: true,
      );
      expect(tester.takeException(), isNull);
      await tester.shoot('cards/asks ${look.name}');
    });

    testWidgets('lending, ${look.name}', (tester) async {
      final app = TestApp(others: [_mac()]);
      for (final request in [
        LendingRequest(
          borrower: const Borrower('mac', 'vera'),
          action: LentAction.readEvents,
          from: DateTime(2026, 3, 19),
          to: DateTime(2026, 3, 20),
        ),
        LendingRequest(
          borrower: const Borrower('mac', 'vera'),
          action: LentAction.createEvent,
          detail: 'Dentist\n→ Home\n${'Bring the papers. ' * 40}',
          from: DateTime(2026, 3, 20, 10),
          chatId: 'c1',
        ),
        const LendingRequest(
          borrower: Borrower('mac', 'vera'),
          action: LentAction.runCommand,
          detail: 'ls -la /workspace',
        ),
      ]) {
        unawaited(app.lending.ask(request, CancelToken()));
      }
      await app.pump(
        tester,
        look: look,
        home: _page([
          for (final open in app.lending.requests.value) LendCard(open),
        ]),
        picture: true,
      );
      expect(tester.takeException(), isNull);
      // The last one is below the screen, where some lists build nothing.
      expect(find.text(shownWords.chatAllowOnce), findsAtLeast(2));
      await tester.shoot('cards/lending ${look.name}');
      await tester.tap(find.text(shownWords.chatMoreOptions).first);
      await tester.pumpAndSettle();
      await tester.shoot('cards/lending more ${look.name}');
    });
  }

  testWidgets('an answer goes to the machine once', (tester) async {
    final mac = _mac()..addAsk(_asks.first);
    final app = TestApp(others: [mac]);
    await app.pump(tester, home: _page([AskCard(_asks.first)]));
    await tester.tap(find.text('Allow once'));
    await tester.tap(find.text('Allow once'));
    await tester.pumpAndSettle();
    expect(mac.calls, ['decide once']);
  });

  testWidgets('a page only the user can go on with opens from the card', (
    tester,
  ) async {
    const ask = ApprovalAsk(
      id: 'p1',
      chat: _chat,
      subject: ApprovalSubject.webRequest,
      toolName: 'browser_ask_user',
      action: 'Show you a web page\nSite: shop.example\nReason: Sign in',
      content: 'Reason: Sign in',
      site: 'shop.example',
      explanation:
          'The page opens on your screen. There you do what only you may do.',
      goesOnInApp: true,
    );
    final mac = _mac()..addAsk(ask);
    final app = TestApp(others: [mac]);
    await app.pump(tester, home: _page([const AskCard(ask)]), picture: true);
    expect(find.text('Vera needs you on a web page'), findsOneWidget);
    expect(find.textContaining('shop.example'), findsOneWidget);
    expect(find.text('Allow once'), findsNothing);
    await tester.shoot('cards/page');
    await tester.tap(find.text('Open the page'));
    await tester.pumpAndSettle();
    expect(mac.calls, ['decide once']);
  });

  testWidgets('a service is connected from the card by its name', (
    tester,
  ) async {
    const ask = ApprovalAsk(
      id: 's1',
      chat: _chat,
      subject: ApprovalSubject.other,
      toolName: 'mcp_manage',
      toolAction: 'connect',
      action: 'Connect: Notion\nAddress: https://mcp.notion.com/mcp',
      site: 'mcp.notion.com',
      explanation: 'You sign in on the page of the service.',
      goesOnInApp: true,
    );
    final mac = _mac()..addAsk(ask);
    final app = TestApp(others: [mac]);
    await app.pump(tester, home: _page([const AskCard(ask)]), picture: true);
    expect(find.text('Vera wants to connect a service'), findsOneWidget);
    expect(find.textContaining('Notion'), findsOneWidget);
    await tester.shoot('cards/connector');
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(mac.calls, ['decide once']);
  });

  testWidgets('a long script opens to its end', (tester) async {
    final script = [
      for (var line = 0; line < 400; line++) 'const line$line = $line;',
    ].join('\n');
    final ask = ApprovalAsk(
      id: 'long',
      chat: _chat,
      subject: ApprovalSubject.phone,
      toolName: 'browser_script',
      toolAction: 'run',
      action: 'Run a script on a web page\n$script',
      site: 'shop.test',
    );
    final app = TestApp(others: [_mac()..addAsk(ask)]);
    await app.pump(tester, home: _page([AskCard(ask)]));
    final card = find.byType(AskCard);
    final height = tester.getSize(card).height;
    expect(height, lessThan(800));
    await tester.tap(find.text('Show all'));
    await tester.pumpAndSettle();
    expect(tester.getSize(card).height, greaterThan(height * 4));
    expect(find.textContaining('const line399 = 399;'), findsOneWidget);
  });

  testWidgets('says what is allowed for good before it is', (tester) async {
    final mac = _mac()..addAsk(_asks.first);
    final app = TestApp(others: [mac]);
    await app.pump(tester, home: _page([AskCard(_asks.first)]));
    await tester.tap(find.text('More options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Always allow'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('From now on this is allowed: git push *.'),
      findsWidgets,
    );
    expect(mac.calls, isEmpty);
  });

  testWidgets('after a failure the user can answer again', (tester) async {
    final mac = _mac()..addAsk(_asks.first);
    final app = TestApp(others: [mac]);
    await app.pump(tester, home: _page([AskCard(_asks.first)]));
    mac.nextTrouble = const Trouble(TroubleKind.timeout);
    await tester.tap(find.text('Allow once'));
    await tester.pumpAndSettle();
    expect(find.text('That took too long.'), findsOneWidget);
    await tester.tap(find.text('Don’t allow'));
    await tester.pumpAndSettle();
    expect(mac.calls, ['decide once', 'decide deny']);
  });

  testWidgets('an answer that came too late does not wait for ever', (
    tester,
  ) async {
    // The machine does not know the request any more.
    final mac = _mac();
    final app = TestApp(others: [mac]);
    await app.pump(tester, home: _page([AskCard(_asks.first)]));
    await tester.tap(find.text('Allow once'));
    await tester.pumpAndSettle();
    expect(find.textContaining('already been answered'), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.tap(find.text('Don’t allow'));
    await tester.pumpAndSettle();
    expect(mac.calls, ['decide once', 'decide deny']);
  });

  testWidgets('a question shows what is hidden, and what is recommended', (
    tester,
  ) async {
    const ask = QuestionAsk(
      id: 'q',
      chat: _chat,
      questions: [
        Question(
          id: 'where',
          text: 'Send it to \u202Egro.knab?',
          choices: [
            QuestionChoice(value: 'Yes', isRecommended: true, detail: 'Fast'),
            QuestionChoice(value: 'No'),
          ],
        ),
      ],
    );
    final app = TestApp(others: [_mac()]);
    await app.pump(tester, home: _page(const [AskCard(ask)]));
    expect(find.textContaining('⟨U+202E⟩'), findsOneWidget);
    expect(find.text('Recommended · Fast'), findsOneWidget);
  });

  for (final look in [AppLooks.glass, AppLooks.materialDark]) {
    testWidgets('a partly answered question, ${look.name}', (tester) async {
      QuestionAsk ask(Map<String, List<String>> given) => QuestionAsk(
        id: 'q',
        chat: _chat,
        questions: const [
          Question(
            id: 'where',
            text: 'Where should I put the backup?',
            choices: [
              QuestionChoice(value: 'On this computer'),
              QuestionChoice(value: 'In the cloud'),
            ],
          ),
          Question(id: 'name', text: 'What should it be called?'),
          Question(
            id: 'when',
            text: 'When?',
            choices: [
              QuestionChoice(value: 'Every day'),
              QuestionChoice(value: 'Every week'),
            ],
          ),
        ],
        given: given,
      );
      final mac = _mac();
      final app = TestApp(others: [mac]);
      final current = ask({
        'where': ['In the cloud'],
      });
      mac.addAsk(current);
      final shown = ValueNotifier(current);
      addTearDown(shown.dispose);
      await app.pump(
        tester,
        look: look,
        home: _page([
          ValueListenableBuilder(
            valueListenable: shown,
            builder: (_, ask, _) => AskCard(ask),
          ),
        ]),
        picture: true,
      );
      expect(find.text(shownWords.chatAnswered(1, 3)), findsOneWidget);
      // On another client, while the card is open here.
      shown.value = ask({
        'where': ['On this computer'],
        'name': ['Berlin'],
      });
      await tester.pumpAndSettle();
      expect(find.text(shownWords.chatAnswered(2, 3)), findsOneWidget);
      expect(find.text('Berlin'), findsOneWidget);
      await tester.shoot('cards/partly answered ${look.name}');
      await tester.ensureVisible(find.text('Every week'));
      await tester.tap(find.text('Every week'));
      await tester.pumpAndSettle();
      expect(find.text(shownWords.chatAnswered(3, 3)), findsOneWidget);
    });
  }

  testWidgets('a question hears that somebody answers it', (tester) async {
    final mac = _mac();
    const question = QuestionAsk(
      id: 'q',
      chat: _chat,
      questions: [
        Question(
          id: 'when',
          text: 'When?',
          allowsSeveral: true,
          choices: [QuestionChoice(value: 'Monday')],
        ),
        Question(id: 'where', text: 'Where to?'),
      ],
    );
    await TestApp(others: [mac])
        .pump(tester, home: _page(const [AskCard(question)]));
    expect(mac.filledIn, isEmpty);
    await tester.tap(find.text('Monday'));
    expect(mac.filledIn, [question]);
    await tester.enterText(find.byType(EditableText), 'Ro');
    expect(mac.filledIn, [question, question]);
    await tester.pumpAndSettle();
  });

  testWidgets('what nobody knows is not made up', (tester) async {
    final app = TestApp(others: [_mac()]);
    const question = QuestionAsk(
      id: 'q',
      chat: _chat,
      questions: [Question(id: 'where', text: 'Where to?')],
    );
    await app.pump(
      tester,
      home: _page([
        AskCard(_asks.first, state: const AskAnswered()),
        const AskCard(question, state: AskAnswered()),
        AskCard(question, state: AskAnswered(at: DateTime(2026, 3, 18))),
        const AskCard(
          question,
          state: AskAnswered(by: 'Ben', answers: {}),
        ),
      ]),
    );
    expect(find.textContaining('another device'), findsNothing);
    expect(find.textContaining('You skipped'), findsOneWidget);
    expect(find.textContaining('Answered · rm -rf build'), findsOneWidget);
    expect(find.textContaining('Answered or skipped'), findsOneWidget);
    expect(find.textContaining('Ben answered'), findsOneWidget);
  });

  testWidgets('the second of two taps does not answer the next request', (
    tester,
  ) async {
    const next = ApprovalAsk(
      id: 'next',
      chat: _chat,
      subject: ApprovalSubject.command,
      action: 'rm -rf ~',
      choices: [ApprovalChoice.once, ApprovalChoice.deny],
    );
    final mac = _mac()
      ..addAsk(_asks.first)
      ..addAsk(next);
    final app = TestApp(others: [mac]);
    await app.pump(
      tester,
      home: _page([AskCard(_asks.first), const AskCard(next)]),
    );
    final below = find.byType(AskCard).last;
    final allow = find.descendant(of: below, matching: find.text('Allow once'));
    await tester.tap(find.text('Allow once').first);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.ensureVisible(allow);
    await tester.tap(allow);
    await tester.pump(const Duration(milliseconds: 100));
    expect(mac.calls, ['decide once']);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(allow);
    await tester.pumpAndSettle();
    expect(mac.calls, ['decide once', 'decide once']);
  });

  testWidgets('what another machine wants to run hides nothing', (
    tester,
  ) async {
    final app = TestApp(others: [_mac()]);
    final desk = app.lending;
    unawaited(
      desk.ask(
        const LendingRequest(
          borrower: Borrower('mac', 'vera'),
          action: LentAction.runCommand,
          detail: 'ls \u202Efr- mr',
        ),
        CancelToken(),
      ),
    );
    await app.pump(tester, home: _page([LendCard(desk.requests.value.single)]));
    expect(find.textContaining('⟨U+202E⟩', findRichText: true), findsOneWidget);
  });

  testWidgets('hidden characters are shown', (tester) async {
    const ask = ApprovalAsk(
      id: 'a9',
      chat: _chat,
      subject: ApprovalSubject.command,
      action: 'echo safe\u202Etxt.exe',
    );
    final app = TestApp(others: [_mac()..addAsk(ask)]);
    await app.pump(tester, home: _page([const AskCard(ask)]));
    expect(find.textContaining('⟨U+202E⟩', findRichText: true), findsOneWidget);
  });

  group('what is asked', () {
    Future<void> show(WidgetTester tester, ApprovalAsk ask) async {
      final app = TestApp(others: [_mac()..addAsk(ask)]);
      await app.pump(tester, home: _page([AskCard(ask)]));
    }

    Finder said(String text) => find.textContaining(text, findRichText: true);

    testWidgets('an event is deleted, by its name and time', (tester) async {
      await show(
        tester,
        const ApprovalAsk(
          id: 'c1',
          chat: _chat,
          subject: ApprovalSubject.phone,
          toolName: 'calendar',
          toolAction: 'delete',
          action: 'Delete an event from your calendar: “Dentist”\nTue 10:00',
          content: '“Dentist”\nTue 10:00',
          canBeUndone: false,
        ),
      );
      expect(said('wants to delete an event'), findsOneWidget);
      expect(said('“Dentist”'), findsOneWidget);
      // The title says it already.
      expect(said('Delete an event from your calendar'), findsNothing);
    });

    testWidgets('a prepared message names who gets it', (tester) async {
      await show(
        tester,
        const ApprovalAsk(
          id: 'c2',
          chat: _chat,
          subject: ApprovalSubject.message,
          toolName: 'compose',
          toolAction: 'text',
          action: 'Prepare a text message\nTo: +49 30 1 (Vera)\nText: Hi',
          content: 'Hi',
          recipients: ['+49 30 1 (Vera)'],
        ),
      );
      expect(said('+49 30 1 (Vera)'), findsOneWidget);
      expect(said('Hi'), findsOneWidget);
    });

    testWidgets('a title for several things hides nothing', (tester) async {
      await show(
        tester,
        const ApprovalAsk(
          id: 'c3',
          chat: _chat,
          subject: ApprovalSubject.phone,
          toolName: 'media',
          toolAction: 'volume',
          action: 'Change the volume\n30%',
          content: '30%',
        ),
      );
      expect(said('Change the volume'), findsOneWidget);
    });

    testWidgets('a site is named once, and never left out', (tester) async {
      const ask = ApprovalAsk(
        id: 'c4',
        chat: _chat,
        subject: ApprovalSubject.phone,
        toolName: 'open',
        toolAction: 'url',
        action: 'Open a web page\nSite: example.org',
        content: '',
        site: 'example.org',
      );
      await show(tester, ask);
      expect(said('example.org'), findsOneWidget);
    });

    testWidgets('without details the whole text is shown', (tester) async {
      await show(
        tester,
        const ApprovalAsk(
          id: 'c5',
          chat: _chat,
          subject: ApprovalSubject.phone,
          toolName: 'clipboard',
          toolAction: 'read',
          action: 'See what you copied',
          content: '',
          runsOn: 'sandbox',
        ),
      );
      expect(said('See what you copied'), findsOneWidget);
      expect(said('Runs in the sandbox'), findsOneWidget);
    });
  });

  testWidgets('there is no answer without a connection', (tester) async {
    final mac = _mac()..addAsk(_asks.first);
    mac.link.value = const LinkConnecting();
    final app = TestApp(others: [mac]);
    await app.pump(tester, home: _page([AskCard(_asks.first)]), settle: false);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Allow once'), warnIfMissed: false);
    await tester.pump();
    expect(mac.calls, isEmpty);
    expect(find.textContaining('Studio Mac isn’t connected'), findsOneWidget);
  });

  testWidgets('a settled request says who did it', (tester) async {
    final app = TestApp(others: [_mac()]);
    await app.pump(
      tester,
      home: _page([
        AskCard(
          _asks.first,
          state: AskAnswered(
            choice: ApprovalChoice.deny,
            by: 'Ana',
            at: DateTime(2026, 3, 18, 9, 30),
          ),
        ),
      ]),
    );
    // Not only that it was a command, but which.
    final command = (_asks.first as ApprovalAsk).action.split('\n').first;
    expect(
      find.textContaining('Ana didn’t allow it · ${command.substring(0, 12)}'),
      findsOneWidget,
    );
  });

  group('the wider answers to another machine', () {
    Future<(TestApp, Future<LendingAnswer>)> show(
      WidgetTester tester,
      LentAction action, {
      String? chatId,
    }) async {
      final app = TestApp(others: [_mac()]);
      final answer = app.lending.ask(
        LendingRequest(
          borrower: const Borrower('mac', 'vera'),
          action: action,
          detail: 'What it is about',
          chatId: chatId,
        ),
        CancelToken(),
      );
      await app.pump(
        tester,
        home: _page([LendCard(app.lending.requests.value.single)]),
      );
      await tester.tap(find.text('More options'));
      await tester.pumpAndSettle();
      return (app, answer);
    }

    testWidgets('are for this chat and never for a shell', (tester) async {
      final (_, answer) = await show(
        tester,
        LentAction.runCommand,
        chatId: 'c1',
      );
      expect(find.text('Always allow'), findsNothing);
      expect(find.text('Never allow'), findsOneWidget);
      expect(find.textContaining('For 8 hours'), findsOneWidget);
      await tester.tap(find.text('Allow for this chat'));
      expect(await answer, LendingAnswer.forThisChat);
    });

    testWidgets('name no chat when the machine did not', (tester) async {
      final (_, answer) = await show(tester, LentAction.readEvents);
      expect(find.text('Allow for this chat'), findsNothing);
      await tester.tap(find.text('Never allow'));
      expect(await answer, LendingAnswer.never);
    });

    testWidgets('ask again before they hold for good', (tester) async {
      final (_, answer) = await show(tester, LentAction.readEvents);
      await tester.tap(find.text('Always allow'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Always allow').last);
      await tester.pumpAndSettle();
      expect(await answer, LendingAnswer.always);
    });
  });

  test('every change on this phone has its own sentence', () {
    final changes = LentAction.values.where((action) => action.isChange);
    final deeds = [for (final action in changes) action.deed];
    expect(deeds.toSet(), hasLength(deeds.length));
  });

  testWidgets('a long note can be read before the answer', (tester) async {
    final app = TestApp(others: [_mac()]);
    unawaited(
      app.lending.ask(
        LendingRequest(
          borrower: const Borrower('mac', 'vera'),
          action: LentAction.createReminder,
          detail: 'Call Ana\n${'Ask about the keys. ' * 100}The end.',
        ),
        CancelToken(),
      ),
    );
    await app.pump(
      tester,
      home: _page([LendCard(app.lending.requests.value.single)]),
    );
    expect(find.textContaining('add a reminder'), findsOneWidget);
    expect(find.text('Allow once').hitTestable(), findsOneWidget);
    expect(find.textContaining('The end.'), findsOneWidget);
    await tester.tap(find.textContaining('Show', findRichText: true).first);
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.textContaining('The end.')).height,
      greaterThan(200),
    );
  });

  testWidgets('a long file leaves room for the answers', (tester) async {
    final app = TestApp(others: [_mac()]);
    final lines = [for (var i = 1; i <= 400; i++) 'line $i of the file'];
    unawaited(
      app.lending.ask(
        LendingRequest(
          borrower: const Borrower('mac', 'vera'),
          action: LentAction.writeFile,
          detail: 'notes.txt\n${lines.join('\n')}',
        ),
        CancelToken(),
      ),
    );
    await app.pump(
      tester,
      home: _page([LendCard(app.lending.requests.value.single)]),
    );
    expect(find.text('Allow once').hitTestable(), findsOneWidget);
    expect(find.textContaining('Show', findRichText: true), findsWidgets);
    expect(find.textContaining('changes something'), findsOneWidget);
  });
}
