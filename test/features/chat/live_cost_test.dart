import 'package:fc_design/fc_design.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/chat/composer/strips.dart';
import 'package:flutterclaw/features/chat/views/conversation.dart';
import 'package:flutterclaw/features/chats/chat_row.dart';
import 'package:flutterclaw/features/routines/routine_row.dart';

import '../../support/heavy_world.dart';
import 'support.dart';

/// What one picture costs while an answer arrives. The numbers are those of
/// `docs/architecture/performance.md`, with a little room.
void main() {
  /// Widgets that are built and render objects that are painted by one frame.
  Future<({int built, int painted})> frame(WidgetTester tester) async {
    var built = 0;
    var painted = 0;
    debugOnRebuildDirtyWidget = (_, _) => built++;
    debugOnProfilePaint = (_) => painted++;
    await tester.pump(const Duration(milliseconds: 125));
    debugOnRebuildDirtyWidget = null;
    debugOnProfilePaint = null;
    return (built: built, painted: painted);
  }

  /// A chat of 200 messages in which an answer begins.
  Future<({FakeChat chat, LiveText live})> openAnswer(
    WidgetTester tester,
    FcLook look,
  ) async {
    final app = TestApp()..fillWithSamples();
    final chat = app.addLongChat(200);
    await app.pump(
      tester,
      at: chatAt(chat.ref),
      look: FcLook(
        look.language,
        size: look.size,
        padding: look.padding,
        reduceMotion: false,
      ),
    );
    final live = LiveText();
    chat
      ..update(isRunning: true, runningSince: tester.binding.clock.now())
      ..add(AgentReply(id: 'live', live: live));
    await tester.play(const Duration(seconds: 1));
    return (chat: chat, live: live);
  }

  Future<void> end(WidgetTester tester, FakeChat chat, LiveText live) async {
    chat.update(isRunning: false);
    live.finish();
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  }

  for (final look in [AppLooks.material, AppLooks.glass]) {
    testWidgets('an answer takes a dozen pictures a second, ${look.name}', (
      tester,
    ) async {
      final (:chat, :live) = await openAnswer(tester, look);
      final pieces = piecesOf(longAnswer * 2).iterator;
      var pictures = 0;
      // Five seconds of a display with 60 Hz, and 50 pieces in each.
      for (var i = 0; i < 300; i++) {
        if (i % 6 != 0 && pieces.moveNext()) live.add(pieces.current);
        await tester.binding.delayed(const Duration(microseconds: 16667));
        if (!tester.binding.hasScheduledFrame) continue;
        pictures++;
        await tester.pump();
      }
      await end(tester, chat, live);
      // The orb and the words share eight a second. The others are for what
      // appears, and for a table or code that gets wider.
      expect(pictures, inInclusiveRange(35, 70));
    });

    testWidgets('an answer paints itself and not the page, ${look.name}', (
      tester,
    ) async {
      final (:chat, :live) = await openAnswer(tester, look);
      // Ends within a block of code, which is the most expensive to go on with.
      live.add(longAnswer.substring(0, 900));
      await tester.play(const Duration(seconds: 1));

      final breath = await frame(tester);
      expect(breath.built, 0, reason: 'the orb only paints');
      expect(breath.painted, lessThan(10));

      live.add('and more of it ');
      final words = await frame(tester);
      expect(words.built, inInclusiveRange(1, 25));
      expect(words.painted, inInclusiveRange(1, 160));

      // The tree for assistive technology is there in every test. It learns how
      // long the chat is with the next words and not in a picture of its own.
      for (var i = 0; i < 100; i++) {
        live.add('and more of it, line $i\n');
        await tester.pump(const Duration(milliseconds: 20));
        expect(tester.binding.hasScheduledFrame, isFalse, reason: 'after $i');
      }

      await end(tester, chat, live);
    });
  }

  testWidgets('a page that opens leaves the one before alone', (tester) async {
    final app = TestApp()
      ..fillWithSamples()
      ..addManyChats();
    await app.pump(tester, at: const Place(destination: Destination.routines));
    final rows = find.byType(RoutineRow).evaluate().toList();
    expect(rows, isNotEmpty);
    final built = <Type>[];
    debugOnRebuildDirtyWidget = (element, _) {
      element.visitAncestorElements((above) {
        if (!rows.contains(above)) return true;
        built.add(element.widget.runtimeType);
        return false;
      });
    };
    app.navigator.go(Destination.chats, []);
    await tester.pump();
    debugOnRebuildDirtyWidget = null;
    // The switches and orbs in them hear that they rest now.
    expect(built.toSet(), isNot(contains(FcRow)));
    await tester.pumpAndSettle();
    expect(find.byType(ChatRow), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a step of the agent builds neither the bars nor the composer', (
    tester,
  ) async {
    final app = TestApp()..fillWithSamples();
    final chat = app.addLongChat(40)
      ..update(isRunning: true, runningSince: DateTime.now());
    Work workOf(int steps) => Work(
      id: 'work',
      isRunning: true,
      entries: [
        for (var i = 0; i < steps; i++)
          ToolStep(id: 'step$i', tool: 'read_file', target: 'page $i.md'),
      ],
    );
    final before = chat.items;
    void show(int steps) => chat.show(
      Timeline(items: [...before, workOf(steps)], state: TimelineState.current),
    );
    show(2);
    await app.pump(tester, at: chatAt(chat.ref));
    final built = <Type>{};
    debugOnRebuildDirtyWidget = (element, _) =>
        built.add(element.widget.runtimeType);
    show(3);
    await tester.pump(const Duration(milliseconds: 125));
    debugOnRebuildDirtyWidget = null;
    expect(built, contains(Conversation));
    expect(built, isNot(contains(FcPage)));
    expect(built, isNot(contains(FcComposer)));
    // What waits for its turn is shown by the composer.
    chat.show(
      Timeline(
        items: [
          ...before,
          workOf(3),
          const UserMessage(id: 'later', text: 'And the roof?', send: Queued()),
        ],
        state: TimelineState.current,
      ),
    );
    await tester.pump(const Duration(milliseconds: 125));
    expect(find.byType(QueuedStrip), findsOne);
    chat.update(isRunning: false);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });
}
