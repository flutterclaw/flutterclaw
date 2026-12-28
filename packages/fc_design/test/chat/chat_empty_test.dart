import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('follows the keyboard without a jump', (tester) async {
    final space = ValueNotifier(640.0);
    addTearDown(space.dispose);
    await tester.pumpFc(
      Align(
        alignment: Alignment.topCenter,
        child: ValueListenableBuilder(
          valueListenable: space,
          builder: (context, height, child) =>
              SizedBox(height: height, child: child),
          child: FcChatEmpty(
            greeting: 'Good morning',
            suggestions: [FcSuggestion(label: 'Plan my day', onTap: () {})],
          ),
        ),
      ),
    );
    Future<double> orbAt(double height) async {
      space.value = height;
      await tester.pump();
      return tester.getSize(find.byType(AgentOrb)).height;
    }

    var last = await orbAt(640);
    expect(last, greaterThan(100));
    for (var height = 620.0; height >= 160; height -= 20) {
      final now = await orbAt(height);
      expect(last - now, inInclusiveRange(0, 8), reason: 'at $height');
      last = now;
    }
    expect(last, lessThan(60));
  });
}
