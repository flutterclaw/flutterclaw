import 'package:fc_design/src/chat/markdown/markdown.dart';
import 'package:fc_design/src/chat/reply_stream.dart';
import 'package:fc_design/src/material/step_clock.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  const moving = FcLook(DesignLanguage.cupertino, reduceMotion: false);

  /// Frames that are asked for in one second of the display.
  Future<int> frames(WidgetTester tester) async {
    var count = 0;
    for (var i = 0; i < 120; i++) {
      await tester.binding.delayed(const Duration(microseconds: 8333));
      if (tester.binding.hasScheduledFrame) {
        count++;
        await tester.pump();
      }
    }
    return count;
  }

  testWidgets('an orb at rest asks for no frames', (tester) async {
    for (final state in [
      OrbState.idle,
      OrbState.needsYou,
      OrbState.failed,
      OrbState.off,
    ]) {
      await pumpAgain(
        tester,
        Center(
          child: AgentOrb(hue: AgentHue.wing, state: state),
        ),
        look: moving,
      );
      expect(await frames(tester), 0, reason: state.name);
      expect(StepClock.instance.isRunning, isFalse);
    }
  });

  testWidgets('orbs at work share at most 24 frames per second', (
    tester,
  ) async {
    await tester.pumpFc(
      const Row(
        children: [
          AgentOrb(hue: AgentHue.wing, state: OrbState.working),
          AgentOrb(hue: AgentHue.coral, state: OrbState.working),
          AgentOrb(hue: AgentHue.leaf, state: OrbState.listening),
        ],
      ),
      look: moving,
      settle: false,
    );
    final count = await frames(tester);
    expect(count, inInclusiveRange(20, 25));
    await tester.pumpWidget(const SizedBox());
    expect(StepClock.instance.isRunning, isFalse);
  });

  testWidgets('small orbs at work share eight frames per second', (
    tester,
  ) async {
    await tester.pumpFc(
      const Row(
        children: [
          AgentOrb(hue: AgentHue.wing, size: 22, state: OrbState.working),
          AgentOrb(hue: AgentHue.coral, size: 48, state: OrbState.working),
        ],
      ),
      look: moving,
      settle: false,
    );
    expect(await frames(tester), inInclusiveRange(7, 9));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('words that arrive while an orb breathes need no frame of their '
      'own', (tester) async {
    final stream = FcReplyStream(text: 'It ');
    addTearDown(stream.dispose);
    await tester.pumpFc(
      Column(
        children: [
          const AgentOrb(hue: AgentHue.wing, size: 28, state: OrbState.working),
          FcMarkdown.live(stream: stream),
        ],
      ),
      look: moving,
      settle: false,
    );
    var count = 0;
    for (var i = 0; i < 240; i++) {
      // Thirty pieces a second, and not in step with anything.
      if (i % 4 == 1) stream.add('goes on ');
      await tester.binding.delayed(const Duration(microseconds: 8333));
      if (!tester.binding.hasScheduledFrame) continue;
      count++;
      await tester.pump();
    }
    expect(count, inInclusiveRange(14, 18));
    expect(stream.text, 'It ${'goes on ' * 60}');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('words that nobody reads any more do not keep the clock', (
    tester,
  ) async {
    final stream = FcReplyStream(text: 'It ');
    addTearDown(stream.dispose);
    void read() => stream.text;
    stream.addListener(read);
    stream.add('goes on ');
    expect(StepClock.instance.isRunning, isTrue);
    // The page goes away between two pieces and the answer does not end.
    stream
      ..add('and on ')
      ..removeListener(read);
    await tester.binding.delayed(const Duration(seconds: 1));
    expect(StepClock.instance.isRunning, isFalse);
    expect(stream.text, 'It goes on and on ');
  });

  testWidgets('nothing moves with less motion', (tester) async {
    await tester.pumpFc(
      const Center(
        child: AgentOrb(hue: AgentHue.wing, state: OrbState.working),
      ),
      look: const FcLook(DesignLanguage.cupertino),
    );
    expect(await frames(tester), 0);
  });

  testWidgets('it rests while nobody can see it', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpFc(
      ListView(
        controller: scroll,
        children: const [
          AgentOrb(hue: AgentHue.wing, state: OrbState.working),
          SizedBox(height: 3000),
        ],
      ),
      look: moving,
      settle: false,
    );
    expect(await frames(tester), greaterThan(5));
    // Out of view but still alive in the cache of the list.
    scroll.jumpTo(100);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(await frames(tester), 0);
    scroll.jumpTo(0);
    await tester.pump();
    expect(await frames(tester), greaterThan(5));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    expect(StepClock.instance.isRunning, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(StepClock.instance.isRunning, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a change of the state is a transition that ends', (
    tester,
  ) async {
    final state = ValueNotifier(OrbState.working);
    addTearDown(state.dispose);
    await tester.pumpFc(
      Center(
        child: ValueListenableBuilder(
          valueListenable: state,
          builder: (context, value, _) =>
              AgentOrb(hue: AgentHue.wing, state: value),
        ),
      ),
      look: moving,
      settle: false,
    );
    await tester.pump(const Duration(milliseconds: 300));
    state.value = OrbState.idle;
    await tester.pumpAndSettle();
    expect(StepClock.instance.isRunning, isFalse);
    expect(await frames(tester), 0);
  });

  testWidgets('only an orb with a label is read', (tester) async {
    await tester.pumpFc(
      const Column(
        children: [
          AgentOrb(hue: AgentHue.wing, emoji: '🦞'),
          AgentOrb(hue: AgentHue.wing, emoji: '🦞', label: 'Molty'),
        ],
      ),
      look: moving,
    );
    expect(find.semantics.byLabel('Molty'), findsOne);
    expect(find.semantics.byLabel(RegExp('🦞')), findsNothing);
  });
}
