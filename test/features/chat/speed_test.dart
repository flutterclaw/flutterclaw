import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/chat/views/line_view.dart';

import 'support.dart';

/// A conversation of [count] items, with some work in every turn.
List<TimelineItem> _conversation(int count) => [
  for (var i = 0; i < count; i++)
    switch (i % 4) {
      0 => UserMessage(id: 'i$i', text: 'Question $i about the garden?'),
      1 => Work(
        id: 'i$i',
        duration: const Duration(seconds: 8),
        entries: [
          for (var step = 0; step < 4; step++)
            ToolStep(id: 'i$i-$step', tool: 'read_file', target: 'notes.md'),
        ],
      ),
      2 => AgentReply(
        id: 'i$i',
        text: 'Answer **$i**: water it twice a week.\n\n- early\n- not at noon',
      ),
      _ => ChatNotice(id: 'i$i', kind: NoticeKind.message, text: 'Note $i'),
    },
];

void main() {
  late TestApp app;

  Future<FakeChat> open(WidgetTester tester, int count) async {
    app = TestApp()..fillWithSamples();
    final chat = app.chatNamed('Trip to Lisbon')
      ..show(
        Timeline(items: _conversation(count), state: TimelineState.current),
      );
    await app.pump(tester, at: chatAt(chat.ref));
    return chat;
  }

  /// What it costs to add a few words to a reply below [count] items.
  Future<({double built, int micros})> token(
    WidgetTester tester,
    int count,
  ) async {
    final chat = await open(tester, count);
    final live = LiveText('It ');
    chat
      ..update(isRunning: true, runningSince: DateTime.now())
      ..add(AgentReply(id: 'live', live: live));
    await tester.pump(const Duration(seconds: 1));
    var built = 0;
    final lines = <Widget>{};
    debugOnRebuildDirtyWidget = (element, _) {
      built++;
      if (element.widget case final LineView line) lines.add(line);
    };
    final times = <int>[];
    const rounds = 60;
    for (var i = 0; i < rounds; i++) {
      live.add('goes on and ');
      final watch = Stopwatch()..start();
      await tester.pump(const Duration(milliseconds: 100));
      times.add(watch.elapsedMicroseconds);
    }
    debugOnRebuildDirtyWidget = null;
    expect(lines, isEmpty, reason: 'only the text itself may be built');
    chat.update(isRunning: false);
    live.finish();
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    times.sort();
    return (built: built / rounds, micros: times[rounds ~/ 2]);
  }

  testWidgets('a token costs the same below 500 items as below 20', (
    tester,
  ) async {
    await token(tester, 20); // Warms up the compiler.
    final short = await token(tester, 20);
    final long = await token(tester, 500);
    debugPrint(
      '20 items: ${short.micros} µs, ${short.built} widgets; '
      '500 items: ${long.micros} µs, ${long.built} widgets',
    );
    expect(long.built, lessThan(short.built + 2));
    expect(long.micros, lessThan(short.micros * 2.5));
  }, semanticsEnabled: false);

  testWidgets('a step builds its own line and no other', (tester) async {
    final chat = await open(tester, 500);
    Work work(int steps) => Work(
      id: 'work',
      isRunning: true,
      entries: [
        for (var i = 0; i < steps; i++)
          ToolStep(
            id: 's$i',
            tool: 'web_search',
            state: i == steps - 1 ? StepState.running : StepState.done,
          ),
      ],
    );
    chat
      ..update(isRunning: true)
      ..put(work(1));
    await tester.pump(const Duration(seconds: 1));
    final built = <String>[];
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget case LineView(:final line)) built.add(line.id);
    };
    chat.put(work(2));
    await tester.pump();
    debugOnRebuildDirtyWidget = null;
    expect(built, hasLength(1));
    chat.update(isRunning: false);
    await tester.pumpWidget(const SizedBox());
  }, semanticsEnabled: false);

  testWidgets('a chat of 2,000 items opens without building them all', (
    tester,
  ) async {
    await open(tester, 2000);
    expect(find.byType(LineView).evaluate().length, lessThan(40));
    expect(find.text('Note 1999'), findsOneWidget);
    await tester.fling(find.byType(FcTranscript), const Offset(0, 800), 4000);
    await tester.pumpAndSettle();
    expect(find.byType(LineView).evaluate().length, lessThan(40));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
