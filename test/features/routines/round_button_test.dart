import 'dart:math' as math;

import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/routines/when/round_button.dart';

void main() {
  for (final label in ['Mo', '31', 'พฤ']) {
    testWidgets('large letters stay inside of the circle, $label', (
      tester,
    ) async {
      await tester.pumpFc(
        Center(
          child: SizedBox(
            width: 44,
            child: RoundButton(
              label: label,
              name: label,
              isChosen: true,
              onTap: () {},
            ),
          ),
        ),
        look: const FcLook(DesignLanguage.material, textScale: 2),
      );
      final text = tester.renderObject<RenderParagraph>(find.text(label));
      final shown = tester.getRect(find.text(label));
      final size = text.text.style!.fontSize! * 2;
      // How far the corners of the letters are from the middle. Capital letters
      // have about 0.7 of the size.
      final corner = Offset(
        shown.width / 2,
        size * 0.7 / 2 * shown.height / text.size.height,
      ).distance;
      expect(corner, lessThanOrEqualTo(FcSpace.x5), reason: '$shown');
      expect(math.max(shown.width, shown.height), greaterThan(FcSpace.x5));
    });
  }
}
