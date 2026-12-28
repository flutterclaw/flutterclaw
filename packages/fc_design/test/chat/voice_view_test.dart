import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final state in FcVoiceState.values) {
    testWidgets('a tap on the orb is heard while ${state.name}', (
      tester,
    ) async {
      var taps = 0;
      await tester.pumpFc(
        FcVoiceView(
          state: state,
          status: 'State',
          onEnd: () {},
          onInterrupt: () => taps++,
        ),
        settle: false,
      );
      await tester.tap(find.byType(AgentOrb));
      expect(taps, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final (window, size) in const [
    ('upright', Size(375, 812)),
    ('on its side', Size(812, 375)),
    ('in a strip', Size(180, 200)),
  ]) {
    testWidgets('long words in the largest letters scroll, $window', (
      tester,
    ) async {
      final note = 'What the agent has to say about itself is long. ' * 3;
      await tester.pumpFc(
        FcVoiceView(
          state: FcVoiceState.listening,
          note: note,
          captions: const [FcCaption('Hello')],
          onEnd: () {},
          onInterrupt: () {},
        ),
        look: FcLook(DesignLanguage.glass, size: size, textScale: 3.1),
        settle: false,
      );
      expect(tester.takeException(), isNull);
      final end = find.bySemanticsLabel('End');
      expect(end.hitTestable(), findsOneWidget);
      final words = tester.element(find.text(note));
      unawaited(Scrollable.ensureVisible(words, alignment: 1));
      await tester.pump();
      expect(
        tester.getBottomLeft(find.text(note)).dy,
        lessThanOrEqualTo(tester.getTopLeft(end).dy),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
