import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/chat/lines/chat_line.dart';
import 'package:flutterclaw/features/chat/lines/chat_lines.dart';
import 'package:flutterclaw/features/chat/views/side_view.dart';

import 'support.dart';

const _question = SideItem(
  id: 's1',
  kind: SideKind.question,
  ask: 'Is Sintra open on Mondays?',
);
const _task = ChatRef(machineId: 'phone', agentId: 'a', chatId: 'c');
const _answer = 'Yes, the **palace** opens at 9:30.\n\n- The park too';

SideItem _item(
  SideState state, {
  SideKind kind = SideKind.question,
  String? ask = 'Is Sintra open on Mondays?',
  ChatRef? chat,
}) => SideItem(id: 's1', kind: kind, ask: ask, state: state, chat: chat);

const _iPhone = EdgeInsets.only(top: 59, bottom: 34);
const List<FcLook> _looks = [
  AppLooks.glass,
  AppLooks.glassDark,
  AppLooks.material,
  AppLooks.materialDark,
  FcLook(DesignLanguage.glass, direction: TextDirection.rtl, padding: _iPhone),
  FcLook(
    DesignLanguage.material,
    size: Size(320, 640),
    textScale: 2,
    padding: EdgeInsets.only(top: 24),
  ),
];

void main() {
  late TestApp app;
  late FakeChat chat;
  setUp(() {
    app = TestApp()..fillWithSamples();
    chat = app.chatNamed('Trip to Lisbon');
  });

  /// Shows [item] at the end of a chat.
  Future<void> show(WidgetTester tester, SideItem item) async {
    chat.add(item);
    // What is waited for turns, so it never settles.
    await app.pump(tester, at: chatAt(chat.ref), settle: false);
    await tester.play(const Duration(milliseconds: 500));
  }

  test('what a turn brings stands before what was asked beside it', () {
    final lines = ChatLines(openedAt: DateTime(2026, 3, 18));
    List<Type> update(List<TimelineItem> items, {bool isRunning = false}) => [
      for (final id in lines.update(
        timeline: Timeline(items: items, state: TimelineState.current),
        details: ChatDetails(
          agent: const AgentSummary(machineId: 'm', id: 'a', name: 'Molty'),
          isRunning: isRunning,
        ),
        asks: const [],
        suggestions: const [],
      ))
        lines[id].runtimeType,
    ];
    const said = UserMessage(id: '1', text: 'Hi');
    expect(update([said, _question], isRunning: true), [
      SaidLine,
      StartLine,
      SideLine,
    ]);
    expect(update([said, const Work(id: 'w', isRunning: true), _question]), [
      SaidLine,
      WorkLine,
      SideLine,
    ]);
    expect(lines['s1'].isNews, isFalse);
    update([said, _item(const SideAnswered('Yes'))]);
    expect(lines['s1'].isNews, isTrue);
  });

  testWidgets('while the answer is on its way one can go on writing', (
    tester,
  ) async {
    await show(tester, _question);
    expect(find.text('Answering on the side'), findsOneWidget);
    expect(find.text('Is Sintra open on Mondays?'), findsOneWidget);
    expect(
      find.text('You can go on writing. This is not kept in the chat.'),
      findsOneWidget,
    );
    await tester.enterText(field(), 'And the ferry?');
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Send'));
    await tester.play(const Duration(milliseconds: 500));
    expect(chat.sent.single.text, 'And the ferry?');
  });

  testWidgets('the answer is Markdown, and can be copied and read aloud', (
    tester,
  ) async {
    await show(tester, _item(const SideAnswered(_answer)));
    final card = find.byType(SideView);
    Finder within(Finder what) => find.descendant(of: card, matching: what);
    expect(find.text('Answered on the side'), findsOneWidget);
    expect(find.text('Not kept in this chat'), findsOneWidget);
    expect(
      within(
        find.textContaining(
          'Yes, the palace opens at 9:30.',
          findRichText: true,
        ),
      ),
      findsOneWidget,
    );
    app.speech.reading = Completer();
    await tester.longPress(
      within(find.textContaining('The park too', findRichText: true)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Copy'), findsWidgets);
    expect(find.text('Select text'), findsWidgets);
    await tester.tap(find.text('Read aloud').last);
    await tester.play(const Duration(milliseconds: 500));
    expect(app.speech.isSpeaking.value, isTrue);
    app.speech.reading!.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('a link in the answer opens', (tester) async {
    await show(
      tester,
      _item(const SideAnswered('See [Mail](mailto:a@example.org).')),
    );
    await tester.tapOnText(find.textRange.ofSubstring('Mail'));
    await tester.pumpAndSettle();
    expect(app.outside.calls.single, contains('mailto'));
  });

  testWidgets('a screen reader hears how far it is', (tester) async {
    final semantics = tester.ensureSemantics();
    await show(tester, _question);
    expect(
      tester.getSemantics(find.text('Answering on the side')),
      isSemantics(isLiveRegion: true, label: 'Answering on the side'),
    );
    chat.put(_item(const SideAnswered('Yes')));
    await tester.play(const Duration(milliseconds: 500));
    expect(
      tester.getSemantics(find.text('Answered on the side')),
      isSemantics(isLiveRegion: true, label: 'Answered on the side'),
    );
    semantics.dispose();
  });

  testWidgets('VoiceOver is told how far it is', (tester) async {
    chat.add(_question);
    await app.pump(
      tester,
      at: chatAt(chat.ref),
      look: AppLooks.glass,
      settle: false,
    );
    // The window of the test has set its own.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(supportsAnnounce: true);
    await tester.play(const Duration(milliseconds: 500));
    tester.takeAnnouncements();
    chat.put(_item(const SideAnswered('Yes')));
    await tester.play(const Duration(milliseconds: 500));
    expect(
      tester.takeAnnouncements().map((it) => it.message),
      contains('Answered on the side'),
    );
  });

  testWidgets('says why there is no answer', (tester) async {
    await show(
      tester,
      _item(
        const SideFailed(
          Trouble(TroubleKind.refusedByMachine, detail: 'The model is busy.'),
        ),
      ),
    );
    expect(find.text('This could not be answered'), findsOneWidget);
    expect(find.text('The model is busy.'), findsOneWidget);
    chat.put(_item(const SideLost()));
    await tester.pumpAndSettle();
    expect(find.text('The answer did not arrive'), findsOneWidget);
    expect(find.textContaining('Ask again'), findsOneWidget);
  });

  testWidgets('a task leads to its chat', (tester) async {
    final other = app.machine.addChat(
      chatId: 'task',
      items: const [AgentReply(id: 'r', text: 'All about the train')],
    );
    await show(
      tester,
      _item(
        const SideAnswered('Compared four ways.'),
        kind: SideKind.task,
        ask: 'Compare every way to Sintra',
        chat: other.ref,
      ),
    );
    expect(find.text('Done in the background'), findsOneWidget);
    await tester.tap(find.text('Open its chat'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('All about the train', findRichText: true),
      findsOneWidget,
    );
    expect(find.byType(SideView), findsNothing);
  });

  testWidgets('a task that waits for the user says so, and leads there', (
    tester,
  ) async {
    final other = app.machine.addChat(
      chatId: 'task',
      items: const [AgentReply(id: 'r', text: 'All about the train')],
    );
    final waiting = _item(
      const SideWaiting(),
      kind: SideKind.task,
      ask: 'Compare every way to Sintra',
      chat: other.ref,
    );
    await show(tester, waiting);
    expect(find.text('Working in the background'), findsOneWidget);
    expect(find.text('Open its chat'), findsNothing);
    app.machine.addAsk(ApprovalAsk(id: 'p', chat: other.ref));
    await tester.play(const Duration(milliseconds: 500));
    expect(
      find.descendant(
        of: find.byType(SideView),
        matching: find.text('Waiting for you'),
      ),
      findsOneWidget,
    );
    expect(find.text('Working in the background'), findsNothing);
    await tester.tap(find.text('Open its chat'));
    await tester.play(const Duration(seconds: 1));
    expect(
      find.textContaining('All about the train', findRichText: true),
      findsOneWidget,
    );
  });

  group('looks right', () {
    for (final look in _looks) {
      for (final (name, items) in [
        (
          'question',
          [
            _item(const SideAnswered(_answer)),
            const SideItem(
              id: 's2',
              kind: SideKind.question,
              ask: 'And the gardens?',
            ),
          ],
        ),
        (
          'task',
          [
            const SideItem(
              id: 's3',
              kind: SideKind.task,
              ask: 'Compare every way to Sintra',
              state: SideAnswered('The train is the best way.'),
              chat: _task,
            ),
            const SideItem(
              id: 's4',
              kind: SideKind.question,
              ask: 'And the ferry?',
              state: SideLost(),
            ),
          ],
        ),
        (
          'waiting',
          [
            const SideItem(
              id: 's5',
              kind: SideKind.task,
              ask: 'Compare every way to Sintra',
              chat: ChatRef(machineId: 'phone', agentId: 'a', chatId: 'd'),
            ),
            const SideItem(
              id: 's6',
              kind: SideKind.task,
              ask: 'Mail the plan to Ben',
              chat: _task,
            ),
          ],
        ),
      ]) {
        testWidgets('$name, ${look.name}', (tester) async {
          app.machine.addAsk(const ApprovalAsk(id: 'p', chat: _task));
          for (final item in [
            const UserMessage(id: 'm1', text: 'What do I need for the tram?'),
            const AgentReply(
              id: 'm2',
              text: 'A Navegante card. You buy it at every metro station.',
            ),
            ...items,
          ]) {
            chat.add(item);
          }
          await app.pump(
            tester,
            at: chatAt(chat.ref),
            look: look,
            picture: true,
            settle: false,
          );
          await tester.play(const Duration(seconds: 1));
          expect(tester.takeException(), isNull);
          await tester.shoot('side/$name ${look.name}');
        });
      }
    }
  });
}
