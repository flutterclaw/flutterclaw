import 'package:clock/clock.dart';
import 'package:fc_design/fc_design.dart';
import 'package:fc_design/src/chat/work/seconds.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  Widget page(Widget child) => SingleChildScrollView(child: child);

  testWidgets('says what the user agrees to by sending again', (tester) async {
    final calls = <String>[];
    await tester.pumpChat(
      page(
        FcUserBubble(
          text: 'Plan the trip',
          state: FcSendState.failed,
          onRetry: () => calls.add('retry'),
          retryLabel: 'Send anyway',
        ),
      ),
    );
    expect(find.text('Try again'), findsNothing);
    await tester.tap(find.text('Send anyway'));
    expect(calls, ['retry']);
  });

  testWidgets('the question is read before the buttons that answer it', (
    tester,
  ) async {
    await tester.pumpChat(
      page(
        FcUserBubble(
          text: 'Plan the trip',
          state: FcSendState.failed,
          problem: 'This costs 4 dollars. Send it?',
          onRetry: () {},
          retryLabel: 'Send anyway',
          onDiscard: () {},
        ),
      ),
    );
    final read = tester.semantics
        .simulatedAccessibilityTraversal()
        .map((node) => node.label)
        .toList();
    expect(
      read.indexWhere((label) => label.contains('4 dollars')),
      lessThan(read.indexWhere((label) => label.contains('Send anyway'))),
    );
    expect(
      tester.getBottomLeft(find.textContaining('4 dollars')).dy,
      lessThanOrEqualTo(tester.getTopLeft(find.text('Send anyway')).dy),
    );
  });

  testWidgets('screen readers have a button for the actions of a message', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    Future<void> show({required bool byReader}) => tester.pumpChat(
      Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(accessibleNavigation: byReader),
          child: page(const FcUserBubble(text: 'Plan the trip', time: '9:41')),
        ),
      ),
    );
    await show(byReader: false);
    expect(find.bySemanticsLabel('Message actions'), findsNothing);
    await show(byReader: true);
    final button = find.bySemanticsLabel('Message actions');
    final size = tester.getSemantics(button).rect.size;
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, greaterThanOrEqualTo(48));
    // A finger at the edge of it counts as well.
    await tester.tapAt(
      tester.getTopRight(find.byType(FcIconButton)) + const Offset(-4, 24),
    );
    await tester.pumpAndSettle();
    expect(find.text('Select text'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('a message of files has its time and its menu', (tester) async {
    await tester.pumpChat(
      page(
        FcUserBubble(
          text: '',
          time: '9:41',
          attachments: [
            const PaintedImage(AgentHue.wing).attachment('beach.jpg'),
          ],
          actions: [FcAction(label: 'New chat from here', onSelected: () {})],
        ),
      ),
    );
    await tester.longPress(find.byType(FcAttachmentGrid));
    await tester.pumpAndSettle();
    expect(find.text('New chat from here'), findsOneWidget);
    expect(find.text('Copy'), findsNothing);
  });

  testWidgets('what the machine said about a failure can be unfolded', (
    tester,
  ) async {
    await tester.pumpChat(
      page(const FcFailure(title: 'No credit', detail: 'HTTP 402: pay first')),
    );
    expect(find.text('HTTP 402: pay first'), findsNothing);
    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    expect(find.text('HTTP 402: pay first'), findsOneWidget);
  });

  testWidgets('what can be done goes below the words together', (tester) async {
    Future<Set<double>> buttons(String retryLabel) async {
      await tester.pumpChat(
        page(
          FcUserBubble(
            text: 'Plan the trip',
            state: FcSendState.failed,
            onRetry: () {},
            retryLabel: retryLabel,
            onEdit: () {},
            onDiscard: () {},
          ),
        ),
      );
      return {
        for (final label in [retryLabel, 'Edit', 'Discard'])
          tester.getCenter(find.text(label)).dy,
      };
    }

    double words() => tester.getCenter(find.text('Not sent')).dy;
    expect((await buttons('Yes')).single, words());
    final below = await buttons('Send it all the same');
    expect(below.single, greaterThan(words()));
  });

  group('a finished reply is announced once', () {
    testWidgets('on iOS', (tester) async {
      final said = <String>[];
      tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler(
        SystemChannels.accessibility,
        (message) async {
          final event = message! as Map;
          if (event['type'] == 'announce') {
            said.add((event['data'] as Map)['message'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler(SystemChannels.accessibility, null),
      );
      final stream = FcReplyStream();
      addTearDown(stream.dispose);
      await tester.pumpChat(
        MediaQuery(
          data: const MediaQueryData(supportsAnnounce: true),
          child: page(FcReply.live(stream: stream, agent: 'Molty')),
        ),
        look: const FcLook(DesignLanguage.cupertino),
      );
      for (final word in ['One ', 'two ', 'three.']) {
        stream.add(word);
        await tester.pump(const Duration(milliseconds: 150));
      }
      expect(said, isEmpty);
      stream.finish();
      await tester.pumpAndSettle();
      expect(said, hasLength(1));
      expect(said.single, contains('Molty replied'));
    });

    testWidgets('on Android', (tester) async {
      final handle = tester.ensureSemantics();
      final live = find.semantics.byPredicate(
        (node) => node.flagsCollection.isLiveRegion,
      );
      final stream = FcReplyStream();
      addTearDown(stream.dispose);
      await tester.pumpChat(page(FcReply.live(stream: stream, agent: 'Molty')));
      stream.add('One two');
      await tester.pump(const Duration(milliseconds: 150));
      expect(live, findsNothing);
      stream.finish();
      await tester.pumpAndSettle();
      expect(live, findsOne);
      handle.dispose();
    });
  });

  testWidgets('a message that has not arrived offers what can be done', (
    tester,
  ) async {
    final calls = <String>[];
    await tester.pumpChat(
      page(
        FcUserBubble(
          text: 'Hello',
          state: FcSendState.failed,
          onRetry: () => calls.add('retry'),
          onEdit: () => calls.add('edit'),
          onDiscard: () => calls.add('discard'),
        ),
      ),
    );
    expect(find.textContaining('Not sent'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    expect(calls, ['retry']);
  });

  testWidgets('copies a message from its menu', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpChat(page(const FcUserBubble(text: 'Hello')));
    await tester.longPress(find.text('Hello'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    expect(copied, 'Hello');
  });

  testWidgets('work opens to its steps, and the steps to their details', (
    tester,
  ) async {
    await tester.pumpChat(
      page(
        const FcWork(
          id: 'w',
          duration: Duration(seconds: 18),
          entries: [
            FcStep(
              id: '1',
              label: 'Checked your calendar',
              target: 'Tomorrow',
              state: FcStepState.done,
              result: '3 events',
              details: [FcDetail.output('Output', 'Dentist')],
            ),
          ],
        ),
      ),
    );
    expect(find.text('Checked your calendar'), findsNothing);
    await tester.tap(find.text('Worked for 18 s · 1 step'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Checked your calendar'), findsOneWidget);
    expect(find.textContaining('Dentist'), findsNothing);
    await tester.tap(find.textContaining('Checked your calendar'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Dentist'), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('the time ticks once per second, and not while hidden', (
    tester,
  ) async {
    var builds = 0;
    final start = clock.now();
    Widget counter({required bool visible}) => TickerMode(
      enabled: visible,
      child: SecondsBuilder.since(
        start,
        builder: (context, time) {
          builds++;
          return Text('${time.inSeconds}');
        },
      ),
    );
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: counter(visible: true),
      ),
    );
    builds = 0;
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(builds, inInclusiveRange(3, 5));
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: counter(visible: false),
      ),
    );
    builds = 0;
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 5));
    expect(builds, 0);
  });

  testWidgets('a voice conversation can do everything without sight', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final calls = <String>[];
    await tester.pumpChat(
      FcVoiceView(
        state: FcVoiceState.listening,
        muted: true,
        captions: const [FcCaption('Hello', isUser: true)],
        onMute: (value) => calls.add('mute $value'),
        onSpeaker: (value) => calls.add('speaker $value'),
        onCaptions: (value) => calls.add('captions $value'),
        onKeyboard: () => calls.add('keyboard'),
        onEnd: () => calls.add('end'),
      ),
      look: const FcLook(DesignLanguage.cupertino),
    );
    expect(find.semantics.byLabel('Muted'), findsOne);
    for (final label in ['Unmute', 'Speaker', 'Captions', 'Keyboard', 'End']) {
      tester.semantics.tap(find.semantics.byLabel(label));
    }
    expect(calls, [
      'mute false',
      'speaker true',
      'captions false',
      'keyboard',
      'end',
    ]);
    expect(tester.binding.hasScheduledFrame, isFalse);
    handle.dispose();
  });

  testWidgets('pictures open in the viewer and close with Escape', (
    tester,
  ) async {
    final pictures = [
      const PaintedImage(AgentHue.lagoon).attachment('one'),
      const PaintedImage(AgentHue.orchid).attachment('two'),
    ];
    final shared = <String>[];
    await tester.pumpChat(
      Builder(
        builder: (context) => FcAttachmentGrid(
          attachments: pictures,
          onOpen: (one) => showFcPictures(
            context,
            pictures: pictures,
            initial: pictures.indexOf(one),
            onShare: (one) => shared.add(one.name),
          ),
        ),
      ),
    );
    await tester.tapAt(
      tester.getTopLeft(find.byType(FcAttachmentGrid)) + const Offset(40, 40),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Share'));
    expect(shared, ['one']);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Share'), findsNothing);
  });

  testWidgets('a reply goes on after its text was replaced', (tester) async {
    final stream = FcReplyStream(text: 'Wrong');
    addTearDown(stream.dispose);
    await tester.pumpChat(page(FcReply.live(stream: stream, agent: 'Molty')));
    stream.replace('Right');
    stream.add(' and more');
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Right and more', findRichText: true), findsOneWidget);
    expect(stream.done, isFalse);
  });

  testWidgets('a step leads to a page of its own', (tester) async {
    var opened = 0;
    await tester.pumpChat(
      page(
        FcWork(
          id: 'work',
          duration: const Duration(seconds: 9),
          entries: [
            FcStep(
              id: 'helper',
              label: 'Compare prices',
              icon: FcIcon.helper,
              onOpen: () => opened++,
            ),
          ],
        ),
      ),
    );
    await tester.tap(find.textContaining('Worked for'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Compare prices'));
    expect(opened, 1);
  });

  testWidgets('thoughts are shown while they arrive', (tester) async {
    final stream = FcReplyStream();
    addTearDown(stream.dispose);
    await tester.pumpChat(
      page(
        FcLiveWork(
          id: 'work',
          label: 'Thinking',
          entries: [FcThinking.live(id: 'thought', stream: stream)],
        ),
      ),
    );
    await tester.tap(find.text('Thinking').first);
    await tester.pump(const Duration(seconds: 1));
    stream.add('They want to swim.');
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      find.textContaining('want to swim', findRichText: true),
      findsWidgets,
    );
    await tester.pumpWidget(const SizedBox());
  });
}
