import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/recordings.dart';
import 'package:flutterclaw/words/words.dart';

import 'support.dart';

const _voice = FakeFile(
  id: 'voice',
  name: 'Voice message 1.m4a',
  mimeType: 'audio/mp4',
  duration: Duration(seconds: 14),
);

void main() {
  TestApp? made;
  TestApp app() => made ??= TestApp()..fillWithSamples();
  setUp(() => made = null);

  Future<FakeChat> open(WidgetTester tester) async {
    final chat = app().chatNamed('Trip to Lisbon')
      ..add(const UserMessage(id: 'said', text: '', files: [_voice]));
    await app().pump(tester, at: chatAt(chat.ref));
    return chat;
  }

  Future<void> tapPlay(WidgetTester tester) async {
    await tester.tap(find.bySemanticsLabel('Play, Voice message 1'));
    await tester.pump();
  }

  Playing? now() => app().recordings.now.value;

  testWidgets('a recording plays where it is, and stops with the chat', (
    tester,
  ) async {
    await open(tester);
    await tapPlay(tester);
    expect(now(), const Playing('voice', PlayState.playing));
    app().navigator.go(Destination.chats, const []);
    await tester.pumpAndSettle();
    expect(now(), isNull);
  });

  testWidgets('one that is taken out of the message does not play on', (
    tester,
  ) async {
    final chat = await open(tester);
    chat.show(const Timeline(state: TimelineState.current));
    chat.draft.value = const ChatMessage(text: 'Listen', files: [_voice]);
    await tester.pumpAndSettle();
    await tapPlay(tester);
    // What is written next to it changes nothing.
    await tester.enterText(field(), 'Listen to this');
    await tester.pumpAndSettle();
    expect(now(), const Playing('voice', PlayState.playing));
    await tester.tap(find.bySemanticsLabel('Remove, Voice message 1'));
    await tester.pumpAndSettle();
    expect(now(), isNull);
    expect(tester.written, 'Listen to this');
  });

  testWidgets('one whose message is thrown away does not play on', (
    tester,
  ) async {
    final chat = await open(tester);
    await tapPlay(tester);
    chat.add(const AgentReply(id: 'more', text: 'I hear you.'));
    await tester.pumpAndSettle();
    expect(now(), const Playing('voice', PlayState.playing));
    chat.show(
      Timeline(
        items: [
          for (final item in chat.items)
            if (item.id != 'said') item,
        ],
        state: TimelineState.current,
      ),
    );
    await tester.pumpAndSettle();
    expect(now(), isNull);
  });

  testWidgets('goes on while the screen is off', (tester) async {
    await open(tester);
    await tapPlay(tester);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(now(), const Playing('voice', PlayState.playing));
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('says so when the rest of it is damaged', (tester) async {
    await open(tester);
    await tapPlay(tester);
    app().recordings.now.value = const Playing('voice', PlayState.broken);
    await tester.pumpAndSettle();
    expect(find.text(shownWords.chatSoundUnknown), findsOne);
    expect(find.bySemanticsLabel('Play, Voice message 1'), findsOne);
    await tester.pump(const Duration(seconds: 12));
    await tester.pumpAndSettle();
  });

  testWidgets('says why it cannot play one', (tester) async {
    await open(tester);
    for (final (problem, words) in [
      (
        const Trouble(TroubleKind.notFound),
        shownWords.trouble(const Trouble(TroubleKind.notFound)),
      ),
      (
        const Trouble(TroubleKind.storageFull),
        shownWords.trouble(const Trouble(TroubleKind.storageFull)),
      ),
    ]) {
      app().recordings.nextTrouble = problem;
      await tapPlay(tester);
      await tester.pumpAndSettle();
      expect(find.text(words), findsOne, reason: '$problem');
      await tester.pump(const Duration(seconds: 12));
      await tester.pumpAndSettle();
    }
  });
}
