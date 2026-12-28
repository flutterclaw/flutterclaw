import 'dart:convert';
import 'dart:math' as math;

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/chat/lines/chat_lines.dart';
import 'package:flutterclaw/features/chat/views/line_view.dart';

import 'support.dart';

/// Turns with everything an agent does, [from] the first one [to] the last one.
List<TimelineItem> _turns(int from, int to) => [
  for (var i = from; i < to; i++) ...[
    UserMessage(id: 'q$i', text: 'Question $i about the garden?'),
    Work(
      id: 'w$i',
      duration: const Duration(seconds: 8),
      entries: [
        for (var step = 0; step < 6; step++)
          ToolStep(id: 'w$i-$step', tool: 'read_file', target: 'notes.md'),
      ],
    ),
    AgentReply(
      id: 'a$i',
      text: 'Answer **$i**: water it twice a week.\n\n- early\n- not at noon',
    ),
  ],
];

const _pixel =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwAD'
    'hgGAWjR9awAAAABJRU5ErkJggg==';

void main() {
  late TestApp app;
  late FakeChat chat;
  setUp(() {
    app = TestApp()..fillWithSamples();
    chat = app.chatNamed('Trip to Lisbon');
  });

  void fill(List<TimelineItem> items, {bool hasOlder = false}) => chat.show(
    Timeline(items: items, hasOlder: hasOlder, state: TimelineState.current),
  );

  Future<void> leave(WidgetTester tester) async {
    chat.update(isRunning: false);
    await tester.pumpWidget(const SizedBox());
  }

  /// Scrolls up until nothing leads to the end any more but the button.
  Future<void> readAbove(WidgetTester tester) async {
    await tester.drag(find.byType(FcTranscript), const Offset(0, 900));
    await tester.pump(const Duration(seconds: 1));
  }

  /// The first line below the bar, and where it is.
  (String, double) beingRead(WidgetTester tester) {
    final lines = [
      for (final element in find.byType(LineView).evaluate())
        if (element.widget case final LineView view)
          (view.line.id, tester.getTopLeft(find.byWidget(view)).dy),
    ]..sort((a, b) => a.$2.compareTo(b.$2));
    return lines.firstWhere((one) => one.$2 > 80);
  }

  double placeOf(WidgetTester tester, String id) => tester
      .getTopLeft(
        find.byWidgetPredicate((one) => one is LineView && one.line.id == id),
      )
      .dy;

  test('2,000 items are sorted within a frame', () {
    final items = _turns(0, 700);
    final lines = ChatLines(openedAt: DateTime(2026));
    final details = ChatDetails(agent: chat.details.value.agent);
    void update() => lines.update(
      timeline: Timeline(items: items, state: TimelineState.current),
      details: details,
    );
    for (var i = 0; i < 30; i++) {
      update();
    }
    // The best of them: other programs run on this computer, too.
    var best = 1 << 30;
    for (var i = 0; i < 50; i++) {
      final watch = Stopwatch()..start();
      update();
      best = math.min(best, watch.elapsedMicroseconds);
    }
    expect(best, lessThan(16000));
  });

  testWidgets('older messages arrive above what is read', (tester) async {
    fill(_turns(100, 130), hasOlder: true);
    chat.older.add(_turns(60, 100));
    await app.pump(tester, at: chatAt(chat.ref), settle: false);
    await tester.play(const Duration(seconds: 1));
    var moves = 0;
    for (var i = 0; i < 40 && chat.items.length < 200; i++) {
      final before = beingRead(tester);
      await tester.drag(find.byType(FcTranscript), const Offset(0, 200));
      await tester.pump();
      final now = placeOf(tester, before.$1);
      await tester.pump(const Duration(milliseconds: 300));
      // What came in above has moved nothing.
      expect(placeOf(tester, before.$1), moreOrLessEquals(now, epsilon: 1));
      moves++;
    }
    expect(chat.items, hasLength(210), reason: 'after $moves moves');
    await leave(tester);
  });

  testWidgets('what happens at the end does not move what is read above', (
    tester,
  ) async {
    fill(_turns(0, 60));
    await app.pump(tester, at: chatAt(chat.ref));
    await readAbove(tester);
    final (id, place) = beingRead(tester);
    final live = LiveText('It ');
    chat
      ..update(isRunning: true, runningSince: DateTime.now())
      ..add(AgentReply(id: 'live', live: live));
    for (var i = 0; i < 20; i++) {
      live.add('goes on and on\n\n');
      await tester.pump(const Duration(milliseconds: 100));
    }
    chat.add(
      AskItem(
        id: 'ask',
        ask: ApprovalAsk(
          id: 'a1',
          chat: chat.ref,
          subject: ApprovalSubject.command,
          action: 'rm -rf build',
          choices: const [ApprovalChoice.once, ApprovalChoice.deny],
        ),
      ),
    );
    await tester.play(const Duration(seconds: 1));
    expect(placeOf(tester, id), moreOrLessEquals(place, epsilon: 1));
    await leave(tester);
  });

  testWidgets('an answer of 100,000 characters grows as fast as a short one', (
    tester,
  ) async {
    fill(_turns(0, 5));
    final live = LiveText();
    chat
      ..update(isRunning: true, runningSince: DateTime.now())
      ..add(AgentReply(id: 'live', live: live));
    await app.pump(tester, at: chatAt(chat.ref), settle: false);
    const words =
        'The garden needs **water** twice a week, as [the book]'
        '(https://example.org) says.\n\n- early\n- not at noon\n\n';
    Future<int> grow(int rounds) async {
      final times = <int>[];
      for (var i = 0; i < rounds; i++) {
        live.add(words);
        final watch = Stopwatch()..start();
        await tester.pump(const Duration(milliseconds: 100));
        times.add(watch.elapsedMicroseconds);
      }
      return times.reduce(math.min);
    }

    await grow(40);
    final short = await grow(40);
    while (live.length < 100000) {
      live.add(words * 10);
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.play(const Duration(seconds: 10));
    final long = await grow(40);
    debugPrint('short: $short µs, 100,000 characters: $long µs');
    expect(long, lessThan(short * 4));
    live.finish();
    chat.put(AgentReply(id: 'live', text: live.text));
    chat.update(isRunning: false);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('not at noon', findRichText: true),
      findsWidgets,
    );
    expect(tester.binding.hasScheduledFrame, isFalse);
  }, semanticsEnabled: false);

  testWidgets('a text that began long ago goes on', (tester) async {
    final live = LiveText('It began');
    fill([
      ..._turns(0, 1),
      AgentReply(id: 'live', live: live),
      for (var i = 0; i < 30; i++)
        ChatNotice(id: 'n$i', kind: NoticeKind.message, text: 'Note $i'),
    ]);
    chat.update(isRunning: true, runningSince: DateTime.now());
    await app.pump(tester, at: chatAt(chat.ref), settle: false);
    await tester.play(const Duration(seconds: 1));
    await tester.dragUntilVisible(
      find.textContaining('It began', findRichText: true),
      find.byType(FcTranscript),
      const Offset(0, 300),
    );
    chat.add(const ChatNotice(id: 'new', kind: NoticeKind.message, text: 'N'));
    await tester.pump();
    live.add(' and goes on.');
    await tester.play(const Duration(seconds: 2));
    expect(
      find.textContaining('and goes on.', findRichText: true),
      findsOneWidget,
    );
    await leave(tester);
  });

  testWidgets('at work the line counts seconds and nothing else moves', (
    tester,
  ) async {
    fill([
      ..._turns(0, 700),
      Work(
        id: 'now',
        isRunning: true,
        at: DateTime.now(),
        entries: const [
          ToolStep(id: 's', tool: 'terminal', state: StepState.running),
        ],
      ),
    ]);
    chat.update(isRunning: true, runningSince: DateTime.now());
    await app.pump(tester, at: chatAt(chat.ref), settle: false);
    await tester.play(const Duration(seconds: 2));
    final built = <String>[];
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget case LineView(:final line)) built.add(line.id);
    };
    await tester.play(const Duration(minutes: 1));
    debugOnRebuildDirtyWidget = null;
    expect(built, isEmpty);
    expect(find.byType(LineView).evaluate().length, lessThan(40));
    await leave(tester);
  });

  testWidgets('30 pictures are decoded as large as they are shown', (
    tester,
  ) async {
    imageCache.clear();
    fill([
      for (var i = 0; i < 30; i++)
        AgentReply(
          id: 'a$i',
          text: 'Picture $i',
          files: [
            FakeFile(
              id: 'p$i',
              name: 'garden$i.png',
              mimeType: 'image/png',
              bytes: base64.decode(_pixel),
              width: 4000,
              height: 3000,
            ),
          ],
        ),
    ]);
    await app.pump(tester, at: chatAt(chat.ref));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.bySemanticsLabel('This picture can’t be shown'), findsNothing);
    final shown = tester.widgetList<Image>(find.byType(Image));
    final wanted = [
      for (final image in shown)
        if (image.image case ResizeImage(
          :final width?,
          imageProvider: final whole,
        ))
          if (whole is! ResizeImage) width,
    ];
    expect(wanted, isNotEmpty);
    expect(wanted, everyElement(lessThan(1500)));
    // Only those near the screen exist.
    expect(imageCache.liveImageCount, lessThan(12));
    await tester.tap(find.bySemanticsLabel(RegExp('garden29.png')).last);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Close'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
