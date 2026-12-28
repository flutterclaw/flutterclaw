import 'dart:math' as math;

import 'package:fc_design/testing.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  const said = 'Connected since this morning';

  onBoth('the mark of a state stands before its first line', (
    tester,
    look,
  ) async {
    for (final icon in [null, FcIcon.warning]) {
      await pumpAgain(
        tester,
        Center(
          child: SizedBox(
            width: 340,
            child: Center(
              child: FcStatus(
                tone: FcTone.danger,
                icon: icon,
                label: said,
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
        look: FcLook(look.language, textScale: 2),
      );
      final text = tester.getRect(find.text(said));
      final mark = tester.getRect(
        icon == null
            ? find.descendant(
                of: find.byType(FcStatus),
                matching: find.byType(DecoratedBox),
              )
            : find.byType(FcIconView),
      );
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: find.text(said), matching: find.byType(RichText)),
      );
      final lines = [
        for (final box in paragraph.getBoxesForSelection(
          const TextSelection(baseOffset: 0, extentOffset: said.length),
        ))
          box.toRect().shift(text.topLeft),
      ];
      expect(lines.map((line) => line.top).toSet().length, greaterThan(1));
      expect(mark.center.dy, closeTo(lines.first.center.dy, 3));
      // Lines that are centered do not leave the mark at the edge: the longest
      // one begins right behind it.
      final start = lines.map((line) => line.left).reduce(math.min);
      expect(start - mark.right, closeTo(6, 0.5));
    }
  });
}
