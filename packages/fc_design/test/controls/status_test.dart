import 'package:fc_design/testing.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  const said = 'Connected since this morning';

  const room = 340.0;

  onBoth('the mark of a state stands before its first line', (
    tester,
    look,
  ) async {
    for (final icon in [null, FcIcon.warning]) {
      await pumpAgain(
        tester,
        Center(
          child: SizedBox(
            width: room,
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
      final status = tester.getRect(find.byType(FcStatus));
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
      final first = paragraph.getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: 1),
      );
      expect(text.height, greaterThan(1.5 * first.single.toRect().height));
      expect(
        mark.center.dy,
        closeTo(text.top + first.single.toRect().center.dy, 3),
      );
      // Lines that are centered do not leave the mark at the edge.
      expect(text.left - mark.right, closeTo(6, 0.5));
      expect(status.width, lessThan(room - 40));
    }
  });
}
