import 'package:fc_design/fc_design.dart';
import 'package:fc_design/src/chat/transcript/jump_button.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

/// A conversation whose messages have the height that the test gives them.
class _Chat extends StatefulWidget {
  const _Chat({required this.count, this.controller, this.hasOlder = false});

  final int count;
  final FcTranscriptController? controller;
  final bool hasOlder;

  @override
  State<_Chat> createState() => _ChatState();
}

class _ChatState extends State<_Chat> {
  late List<String> ids = [for (var i = 0; i < widget.count; i++) 'm$i'];
  final heights = <String, double>{};

  /// What is above the mark of a message, inside of it.
  final above = <String, ValueNotifier<double>>{};
  var insets = const EdgeInsets.only(top: 100, bottom: 80);
  double? width;
  double? pixelRatio;
  var older = 0;

  void change(VoidCallback change) => setState(change);

  ValueNotifier<double> aboveOf(String id) =>
      above.putIfAbsent(id, () => ValueNotifier(0));

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topLeft,
    child: SizedBox(
      width: width,
      child: MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(padding: insets, devicePixelRatio: pixelRatio),
        child: FcTranscript(
          ids: ids,
          controller: widget.controller,
          hasOlder: widget.hasOlder,
          onLoadOlder: () => older++,
          gap: (_, _) => 20,
          itemBuilder: (context, id) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ValueListenableBuilder(
                valueListenable: aboveOf(id),
                builder: (context, height, _) => SizedBox(height: height),
              ),
              Text(id, key: ValueKey('mark $id')),
              Text(
                'word ' * (heights[id] ?? 60).toInt(),
                key: ValueKey('text $id'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

void main() {
  Finder mark(int i) => find.byKey(ValueKey('mark m$i'));

  Future<_ChatState> pump(
    WidgetTester tester, {
    int count = 60,
    FcTranscriptController? controller,
    bool hasOlder = false,
    bool reduceMotion = true,
    DesignLanguage language = DesignLanguage.cupertino,
  }) async {
    await tester.pumpChat(
      _Chat(count: count, controller: controller, hasOlder: hasOlder),
      look: FcLook(language, reduceMotion: reduceMotion),
      settle: !hasOlder,
    );
    return tester.state(find.byType(_Chat));
  }

  double top(WidgetTester tester, int i) => tester.getTopLeft(mark(i)).dy;
  double end(WidgetTester tester, int i) =>
      tester.getBottomLeft(find.byKey(ValueKey('text m$i'))).dy;

  // 852 high, 80 covered at the bottom, 16 of space above that.
  const bottom = 852.0 - 80 - 16;

  group('opens', () {
    testWidgets('at the end, in the first frame', (tester) async {
      await tester.pumpChat(const _Chat(count: 3000), settle: false);
      expect(end(tester, 2999), bottom);
      final before = top(tester, 2999);
      await tester.pumpAndSettle();
      expect(top(tester, 2999), before);
      // Only what is near the screen exists.
      expect(find.byType(_Chat).evaluate(), hasLength(1));
      expect(mark(2900), findsNothing);
    });

    testWidgets('at the first unread message, below the bar', (tester) async {
      final controller = FcTranscriptController(
        initialPlace: const FcReadingPlace('m30'),
      );
      await tester.pumpChat(
        _Chat(count: 60, controller: controller),
        settle: false,
      );
      expect(top(tester, 30), 112);
      await tester.pumpAndSettle();
      expect(top(tester, 30), 112);
      expect(controller.atEnd, isFalse);
      expect(controller.place, const FcReadingPlace('m30'));
    });

    testWidgets('at the end if little is unread', (tester) async {
      final controller = FcTranscriptController(
        initialPlace: const FcReadingPlace('m59'),
      );
      await pump(tester, controller: controller);
      expect(end(tester, 59), bottom);
      expect(controller.atEnd, isTrue);
    });

    testWidgets('where it was left', (tester) async {
      final controller = FcTranscriptController();
      await pump(tester, controller: controller);
      await tester.drag(find.byType(FcTranscript), const Offset(0, 900));
      await tester.pumpAndSettle();
      final place = controller.place!;
      final id = int.parse(place.id.substring(1));
      final before = top(tester, id);
      await pump(
        tester,
        controller: FcTranscriptController(initialPlace: place),
      );
      expect(top(tester, id), moreOrLessEquals(before, epsilon: 0.01));
    });

    testWidgets('at the top when it does not fill the view', (tester) async {
      await pump(tester, count: 2);
      expect(top(tester, 0), 116);
    });

    testWidgets('with messages that arrive later', (tester) async {
      final chat = await pump(tester, count: 0);
      chat.change(() => chat.ids = [for (var i = 0; i < 50; i++) 'm$i']);
      await tester.pump();
      expect(end(tester, 49), bottom);
    });
  });

  group('at the end', () {
    testWidgets('follows a growing reply in the same frame', (tester) async {
      final chat = await pump(tester);
      for (var words = 60; words < 1000; words += 37) {
        chat.change(() => chat.heights['m59'] = words.toDouble());
        await tester.pump();
        expect(end(tester, 59), moreOrLessEquals(bottom, epsilon: 0.01));
      }
    });

    testWidgets('follows growth inside of older messages', (tester) async {
      final chat = await pump(tester);
      chat.aboveOf('m57').value = 300;
      await tester.pump();
      expect(end(tester, 59), moreOrLessEquals(bottom, epsilon: 0.01));
    });

    testWidgets('stays at the end when the keyboard opens', (tester) async {
      final chat = await pump(tester);
      for (var inset = 80.0; inset <= 380; inset += 60) {
        chat.change(() => chat.insets = EdgeInsets.only(bottom: inset));
        await tester.pump();
        expect(
          end(tester, 59),
          moreOrLessEquals(852 - inset - 16, epsilon: 0.01),
        );
      }
    });

    testWidgets('shows a message that is added, without motion', (
      tester,
    ) async {
      final chat = await pump(tester);
      chat.change(() => chat.ids = [...chat.ids, 'm60']);
      await tester.pump();
      expect(end(tester, 60), moreOrLessEquals(bottom, epsilon: 0.01));
    });

    testWidgets('slides to a message that is added', (tester) async {
      final chat = await pump(tester, reduceMotion: false);
      final before = top(tester, 59);
      chat.change(() => chat.ids = [...chat.ids, 'm60']);
      await tester.pump();
      expect(top(tester, 59), moreOrLessEquals(before, epsilon: 0.01));
      var last = before;
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(top(tester, 59), lessThanOrEqualTo(last + 0.01));
        last = top(tester, 59);
      }
      expect(end(tester, 60), moreOrLessEquals(bottom, epsilon: 0.01));
      expect(SchedulerBinding.instance.hasScheduledFrame, isFalse);
    });

    testWidgets('arrives when the list gets a new position on the way', (
      tester,
    ) async {
      final chat = await pump(tester, reduceMotion: false);
      chat.change(() => chat.ids = [...chat.ids, 'm60']);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      chat.change(() => chat.pixelRatio = 1.5);
      await tester.pumpAndSettle();
      expect(end(tester, 60), moreOrLessEquals(bottom, epsilon: 0.01));
    });

    testWidgets('keeps up while it slides', (tester) async {
      final chat = await pump(tester, reduceMotion: false);
      chat.change(() => chat.ids = [...chat.ids, 'm60']);
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        chat.change(() => chat.heights['m60'] = 60.0 + i * 10);
      }
      await tester.pumpAndSettle();
      expect(end(tester, 60), moreOrLessEquals(bottom, epsilon: 0.01));
    });

    // Whether the last one is laid out decides whether the height of everything is
    // known or guessed, and that decides where the last one is.
    testWidgets('slides past messages of very different height', (
      tester,
    ) async {
      for (var height = 100; height <= 2400; height += 100) {
        for (final last in [1.0, 60.0, 900.0]) {
          final chat = await pump(tester, count: 3, reduceMotion: false);
          chat.change(() {
            chat.heights
              ..['m3'] = height.toDouble()
              ..['m4'] = last;
            chat.ids = [...chat.ids, 'm3', 'm4'];
          });
          final before = <int, double>{};
          for (var i = 0; i < 30; i++) {
            await tester.pump(const Duration(milliseconds: 16));
            expect(tester.takeException(), isNull, reason: '$height, $last');
            for (final one in [2, 3, 4]) {
              if (mark(one).evaluate().isEmpty) continue;
              final now = top(tester, one);
              if (before[one] case final before?) {
                expect(
                  before - now,
                  inInclusiveRange(-0.01, 120),
                  reason: 'm$one jumps in frame $i: $height, $last',
                );
              }
              before[one] = now;
            }
          }
          expect(end(tester, 4), moreOrLessEquals(bottom, epsilon: 0.01));
          await tester.pumpWidget(const SizedBox());
        }
      }
    });
  });

  group('while reading', () {
    late FcTranscriptController controller;

    /// Scrolls up and returns a message in the middle of the screen.
    Future<(_ChatState, int)> read(
      WidgetTester tester, {
      double by = 1500,
      bool hasOlder = false,
      DesignLanguage language = DesignLanguage.cupertino,
    }) async {
      controller = FcTranscriptController();
      final chat = await pump(
        tester,
        controller: controller,
        hasOlder: hasOlder,
        language: language,
      );
      final gesture = await tester.startGesture(const Offset(200, 200));
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(Offset(0, by / 10));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pump(const Duration(milliseconds: 200));
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 500));
      final id = [
        for (var i = 0; i < 60; i++)
          if (mark(i).evaluate().isNotEmpty &&
              top(tester, i) > 300 &&
              top(tester, i) < 600)
            i,
      ].first;
      return (chat, id);
    }

    for (final language in DesignLanguage.values) {
      testWidgets('nothing moves: ${language.name}', (tester) async {
        final (chat, id) = await read(tester, language: language);
        final before = top(tester, id);
        Future<void> still(String what, VoidCallback change) async {
          chat.change(change);
          await tester.pump();
          expect(mark(id), findsOneWidget, reason: what);
          expect(
            top(tester, id),
            moreOrLessEquals(before, epsilon: 0.01),
            reason: what,
          );
          await tester.pumpAndSettle();
          expect(
            top(tester, id),
            moreOrLessEquals(before, epsilon: 0.01),
            reason: '$what, later',
          );
        }

        await still('the reply grows', () => chat.heights['m59'] = 900);
        await still('a message is added', () => chat.ids = [...chat.ids, 'n']);
        await still(
          'one above gets a picture',
          () => chat.aboveOf('m${id - 2}').value = 300,
        );
        await still(
          'one above loses it',
          () => chat.aboveOf('m${id - 2}').value = 5,
        );
        await still('one below grows', () => chat.heights['m${id + 1}'] = 300);
        await still(
          'older ones load',
          () => chat.ids = [for (var i = 0; i < 40; i++) 'old$i', ...chat.ids],
        );
        await still(
          'one above is deleted',
          () => chat.ids = [...chat.ids]..remove('m${id - 4}'),
        );
        await still(
          'the keyboard opens',
          () => chat.insets = const EdgeInsets.only(top: 100, bottom: 400),
        );
        await still(
          'the keyboard closes',
          () => chat.insets = const EdgeInsets.only(top: 100, bottom: 80),
        );
        await still('everything goes on', () => chat.heights['m59'] = 1400);
      });
    }

    testWidgets('messages that give way to longer ones', (tester) async {
      for (var from = 11; from < 20; from++) {
        final chat = await pump(
          tester,
          count: 20,
          controller: FcTranscriptController(
            initialPlace: const FcReadingPlace('m10'),
          ),
        );
        final before = top(tester, 10);
        // As when a message is edited or answered again.
        chat.change(() {
          chat.ids = [
            ...chat.ids.take(from),
            for (var i = 0; i < 4; i++) 'new $i',
          ];
          chat.heights['new 0'] = 2400;
        });
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'from $from');
        expect(top(tester, 10), moreOrLessEquals(before, epsilon: 0.01));
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('growth above the screen, inside of the message that is read', (
      tester,
    ) async {
      final (chat, id) = await read(tester);
      chat.change(() => chat.heights['m$id'] = 3000);
      await tester.pump();
      // Into the middle of the long message.
      final gesture = await tester.startGesture(const Offset(200, 700));
      for (var i = 0; i < 12; i++) {
        await gesture.moveBy(const Offset(0, -50));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pump(const Duration(milliseconds: 200));
      await gesture.up();
      await tester.pumpAndSettle();
      final text = find.byKey(ValueKey('text m$id'));
      expect(mark(id), findsOneWidget);
      expect(tester.getTopLeft(text).dy, lessThan(0));
      // Nothing begins in view above the text, so the text is what stays.
      final before = tester.getTopLeft(text).dy;
      chat.aboveOf('m$id').value = 240;
      await tester.pump();
      expect(
        tester.getTopLeft(text).dy,
        moreOrLessEquals(before, epsilon: 0.01),
      );
    });

    testWidgets('another width keeps the line that is read', (tester) async {
      final (chat, id) = await read(tester);
      final first = [
        for (var i = id - 5; i <= id; i++)
          if (mark(i).evaluate().isNotEmpty && end(tester, i) > 112) i,
      ].first;
      final before = top(tester, first);
      chat.change(() => chat.width = 250);
      await tester.pump();
      expect((top(tester, first) - before).abs(), lessThan(120));
      chat.change(() => chat.width = null);
      await tester.pump();
      expect((top(tester, first) - before).abs(), lessThan(20));
    });

    testWidgets('a growing reply does not disturb a fling', (tester) async {
      final (chat, _) = await read(tester);
      await tester.fling(find.byType(FcTranscript), const Offset(0, 300), 2500);
      // The reference travels as if nothing happened.
      double? last;
      int? id;
      for (var i = 0; i < 30; i++) {
        chat.change(() => chat.heights['m59'] = 60.0 + i * 40);
        await tester.pump(const Duration(milliseconds: 16));
        if (id != null && mark(id).evaluate().isNotEmpty) {
          final now = top(tester, id);
          expect(now, greaterThanOrEqualTo(last! - 0.01));
          expect(now - last, lessThan(60));
        }
        id = [
          for (var i = 0; i < 60; i++)
            if (mark(i).evaluate().isNotEmpty &&
                top(tester, i) > 200 &&
                top(tester, i) < 500)
              i,
        ].firstOrNull;
        last = id == null ? null : top(tester, id);
      }
    });

    testWidgets('counts what is added and leads back to the end', (
      tester,
    ) async {
      final (chat, _) = await read(tester);
      expect(controller.atEnd, isFalse);
      expect(controller.unseen, 0);
      expect(find.bySemanticsLabel('Go to the latest message'), findsOneWidget);
      chat.change(() => chat.ids = [...chat.ids, 'm60', 'm61']);
      await tester.pumpAndSettle();
      expect(controller.unseen, 2);
      await tester.tap(find.bySemanticsLabel('2 new messages'));
      await tester.pumpAndSettle();
      expect(end(tester, 61), moreOrLessEquals(bottom, epsilon: 0.01));
      expect(controller.atEnd, isTrue);
      expect(controller.unseen, 0);
    });

    testWidgets('what the user sends comes into view', (tester) async {
      final (chat, _) = await read(tester, by: 4000);
      chat.change(() => chat.ids = [...chat.ids, 'm60']);
      controller.toEnd();
      await tester.pumpAndSettle();
      expect(end(tester, 60), moreOrLessEquals(bottom, epsilon: 0.01));
    });

    testWidgets('asks for older messages once', (tester) async {
      final (chat, _) = await read(tester, by: 20000, hasOlder: true);
      expect(chat.older, 1);
      chat.change(() => chat.heights['m0'] = 90);
      await tester.pump();
      expect(chat.older, 1);
      chat.change(
        () => chat.ids = [for (var i = 0; i < 30; i++) 'old$i', ...chat.ids],
      );
      await tester.pump();
      await tester.pump();
      expect(chat.older, 1, reason: 'far enough from the first one again');
    });
  });

  testWidgets('goes to a message that a search has found', (tester) async {
    final controller = FcTranscriptController();
    await pump(tester, count: 2000, controller: controller);
    controller.show('m700');
    await tester.pump();
    expect(top(tester, 700), moreOrLessEquals(112, epsilon: 0.01));
    controller.toEnd();
    await tester.pumpAndSettle();
    expect(end(tester, 1999), moreOrLessEquals(bottom, epsilon: 0.01));
  });

  testWidgets('a fold that opens at the end keeps its title in place', (
    tester,
  ) async {
    final chat = await pump(tester);
    final before = top(tester, 58);
    FcTranscript.keepStill(tester.element(mark(58)));
    for (var height = 60.0; height <= 600; height += 60) {
      chat.change(() => chat.heights['m58'] = height);
      await tester.pump(const Duration(milliseconds: 16));
      expect(top(tester, 58), moreOrLessEquals(before, epsilon: 0.01));
    }
    await tester.pump(const Duration(seconds: 2));
    // It closes again, and the conversation is at its end as before.
    FcTranscript.keepStill(tester.element(mark(58)));
    chat.change(() => chat.heights['m58'] = 60);
    await tester.pump();
    expect(end(tester, 59), moreOrLessEquals(bottom, epsilon: 0.01));
    await tester.pump(const Duration(seconds: 2));
    chat.change(() => chat.heights['m59'] = 200);
    await tester.pump();
    expect(end(tester, 59), moreOrLessEquals(bottom, epsilon: 0.01));
  });

  testWidgets('Tab leads through the messages and then to the end', (
    tester,
  ) async {
    const place = FcReadingPlace('0');
    await tester.pumpFcApp(
      home: FcTranscript(
        ids: [for (var i = 0; i < 5; i++) '$i'],
        controller: FcTranscriptController(initialPlace: place),
        itemBuilder: (context, id) => Column(
          // In the middle, where the button that leads to the end is too.
          children: [
            FcButton(label: 'Message $id', onPressed: () {}),
            // The last one goes on far below its button.
            SizedBox(height: id == '4' ? 1500 : 200),
          ],
        ),
      ),
    );
    final way = <String>[];
    while (!way.contains('the end')) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      final place = FocusManager.instance.primaryFocus!.rect.center;
      final here = [
        for (var i = 0; i < 5; i++)
          if (find.text('Message $i').evaluate().isNotEmpty &&
              tester.getRect(find.text('Message $i')).contains(place))
            'Message $i',
        if (tester.getRect(find.byType(JumpButton)).contains(place)) 'the end',
      ].single;
      if (here != 'the end') {
        expect(
          tester.getRect(find.byType(JumpButton)).top,
          greaterThan(tester.getRect(find.text(here)).bottom),
        );
      }
      expect(way, isNot(contains(here)));
      way.add(here);
    }
    expect(way, [for (var i = 0; i < 5; i++) 'Message $i', 'the end']);
  });

  testWidgets('asks for no frames at rest', (tester) async {
    await pump(tester, reduceMotion: false);
    expect(SchedulerBinding.instance.hasScheduledFrame, isFalse);
  });
}
