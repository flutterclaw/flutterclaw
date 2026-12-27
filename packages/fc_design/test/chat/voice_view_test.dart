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
}
