import 'package:fc_design/testing.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

/// Apart from the other tests of fields: with the letters of the test all words
/// of the same number of characters are equally wide.
void main() {
  setUpAll(loadFcFonts);

  onBoth('large text keeps the widest word of a hint whole', (
    tester,
    look,
  ) async {
    // "studio.ts.net" has the most characters, and the address is wider.
    const address = '192.168.1.20';
    const hint = '$address、studio.ts.net';
    for (var width = 240.0; width <= 320; width += 10) {
      await pumpAgain(
        tester,
        Center(
          child: SizedBox(
            width: width,
            child: const FcTextField(hint: hint, pasteButton: true),
          ),
        ),
        look: FcLook(look.language, textScale: 2),
      );
      final words = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.text(hint),
          matching: find.byType(RichText),
          matchRoot: true,
        ),
      );
      // What is shown has invisible marks between the letters, so the ends of
      // the address are looked for in it.
      final shown = words.text.toPlainText();
      double lineOf(int at) => words
          .getBoxesForSelection(
            TextSelection(baseOffset: at, extentOffset: at + 1),
          )
          .single
          .top;
      expect(lineOf(shown.indexOf('0')), lineOf(0), reason: 'at $width');
    }
  });
}
