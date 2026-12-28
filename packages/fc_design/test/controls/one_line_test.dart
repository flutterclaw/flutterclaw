import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const style = TextStyle(fontSize: 17, height: 22 / 17);

  /// How the line looks in a place of this [width]: its size on the screen, and
  /// whether something of the text is missing.
  Future<(Rect, bool)> shown(
    WidgetTester tester,
    double width, {
    double textScale = 1,
    TextDirection direction = TextDirection.ltr,
  }) async {
    // The stage keeps its page as long as it is the same stage.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpFc(
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: width,
          child: const FcOneLine('Ask Molty anything', style: style),
        ),
      ),
      look: FcLook(
        DesignLanguage.cupertino,
        textScale: textScale,
        direction: direction,
      ),
    );
    final text = find.byType(RichText);
    return (
      tester.getRect(text),
      tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
    );
  }

  testWidgets('large text shrinks to its usual size before it is cut', (
    tester,
  ) async {
    final (usual, isCut) = await shown(tester, 390);
    expect(isCut, isFalse);
    expect(usual.height, 22);

    final (large, isLargeCut) = await shown(tester, 390, textScale: 2);
    expect(isLargeCut, isFalse);
    expect(large.height, 44);

    final (tight, isTightCut) = await shown(
      tester,
      usual.width + 20,
      textScale: 2,
    );
    expect(isTightCut, isFalse);
    expect(tight.height, inExclusiveRange(22, 26));

    final (least, isLeastCut) = await shown(
      tester,
      usual.width - 40,
      textScale: 2,
    );
    expect(isLeastCut, isTrue);
    expect(least.height, moreOrLessEquals(22, epsilon: 0.5));
  });

  testWidgets('begins where the text of the language begins', (tester) async {
    final (rect, _) = await shown(tester, 390, direction: TextDirection.rtl);
    expect(rect.right, 390);
  });
}
