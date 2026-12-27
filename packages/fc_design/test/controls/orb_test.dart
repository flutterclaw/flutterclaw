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
    expect(await frames(tester), greaterThan(10));
    // Out of view but still alive in the cache of the list.
    scroll.jumpTo(100);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(await frames(tester), 0);
    scroll.jumpTo(0);
    await tester.pump();
    expect(await frames(tester), greaterThan(10));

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
