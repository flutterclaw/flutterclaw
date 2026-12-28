import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const _sentence = 'Your agents, on this phone and wherever they live';

void main() {
  testWidgets('no word stands alone in the last line', (tester) async {
    double last(WidgetTester tester) {
      final text = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.text(_sentence),
          matching: find.byType(RichText),
        ),
      );
      final boxes = text.getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: _sentence.length),
      );
      final widths = [
        for (final top in {for (final box in boxes) box.top})
          boxes
              .where((box) => box.top == top)
              .fold(0.0, (sum, box) => sum + box.right - box.left),
      ];
      expect(widths.length, greaterThan(1));
      return widths.last / widths.first;
    }

    Widget page(Widget child) =>
        Center(child: SizedBox(width: 340, child: child));
    await tester.pumpFc(
      page(const Text(_sentence, textAlign: TextAlign.center)),
    );
    final height = tester.getSize(find.text(_sentence)).height;
    expect(last(tester), lessThan(0.3));
    await tester.pumpWidget(const SizedBox());
    await tester.pumpFc(page(const FcBalancedText(_sentence)));
    expect(last(tester), greaterThan(0.5));
    // It takes no more lines for that, and stays in the middle.
    expect(tester.getSize(find.text(_sentence)).height, height);
    expect(
      tester.getCenter(find.text(_sentence)).dx,
      closeTo(tester.getCenter(find.byType(FcBalancedText)).dx, 0.5),
    );
  });

  testWidgets('an address keeps its order in a language from right to left', (
    tester,
  ) async {
    const address = 'https://mcp.notion.example/mcp/';
    const said = 'الهاتف متصل';
    await tester.pumpFc(
      const Column(children: [FcBalancedText(address), FcBalancedText(said)]),
      look: const FcLook(
        DesignLanguage.cupertino,
        direction: TextDirection.rtl,
      ),
    );
    TextDirection of(String text) => tester
        .renderObject<RenderParagraph>(
          find.descendant(of: find.text(text), matching: find.byType(RichText)),
        )
        .textDirection;
    // Its last stroke would stand before everything else.
    expect(of(address), TextDirection.ltr);
    expect(of(said), TextDirection.rtl);
  });

  testWidgets('works where a parent asks how large it would be', (
    tester,
  ) async {
    await tester.pumpFc(
      const Center(
        child: SizedBox(
          width: 300,
          child: IntrinsicHeight(child: FcBalancedText(_sentence)),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text(_sentence), findsOneWidget);
  });
}
