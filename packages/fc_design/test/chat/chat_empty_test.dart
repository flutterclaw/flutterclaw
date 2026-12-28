import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/rendering.dart';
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

  testWidgets('no word stands alone below the greeting', (tester) async {
    const detail = 'Molty answers with Claude Sonnet 5.6';
    for (final onDetail in [null, () {}]) {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpFc(
        FcChatEmpty(
          greeting: 'Good morning',
          detail: detail,
          onDetail: onDetail,
        ),
        look: const FcLook(
          DesignLanguage.glass,
          size: Size(402, 874),
          textScale: 1.353,
        ),
      );
      final text = tester.renderObject<RenderParagraph>(
        find.descendant(of: find.text(detail), matching: find.byType(RichText)),
      );
      final lines = <double, double>{};
      for (final box in text.getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: detail.length),
      )) {
        lines[box.top] = (lines[box.top] ?? 0) + box.right - box.left;
      }
      expect(lines, hasLength(2));
      expect(lines.values.last, greaterThan(lines.values.first / 2));
    }
  });

  testWidgets('a phone of Apple shows the offers as tiles, unless the text is '
      'large', (tester) async {
    Future<(Rect, Rect)> first(FcLook look) async {
      await tester.pumpFc(
        SingleChildScrollView(
          child: FcSuggestions(
            suggestions: [
              for (final name in ['One', 'Two', 'Three', 'Four'])
                FcSuggestion(
                  label: name,
                  detail: name == 'Three' ? 'With sources from the web' : null,
                  icon: FcIcon.chats,
                  onTap: () {},
                ),
            ],
          ),
        ),
        look: look,
      );
      expect(tester.takeException(), isNull);
      return (
        tester.getRect(find.text('One')),
        tester.getRect(find.text('Two')),
      );
    }

    double heightOf(String name) => tester
        .getSize(
          find.ancestor(
            of: find.text(name),
            matching: find.byType(TappableSurface),
          ),
        )
        .height;

    var (one, two) = await first(const FcLook(DesignLanguage.glass));
    expect(heightOf('Three'), moreOrLessEquals(heightOf('One')));
    expect(two.top, one.top);
    expect(two.left, greaterThan(one.right));
    (one, two) = await first(const FcLook(DesignLanguage.glass, textScale: 2));
    expect(two.top, greaterThan(one.bottom));
    (one, two) = await first(const FcLook(DesignLanguage.material));
    expect(two.top, greaterThan(one.bottom));
  });

  testWidgets('the greeting is the largest text, as long as its words fit', (
    tester,
  ) async {
    for (final design in DesignLanguage.values) {
      Future<double> sizeOf(String greeting, double textScale) async {
        final look = FcLook(design, textScale: textScale);
        await tester.pumpFc(
          Center(
            child: SizedBox(
              width: 320,
              height: 640,
              child: FcChatEmpty(greeting: greeting),
            ),
          ),
          look: look,
        );
        return tester.widget<Text>(find.text(greeting)).style!.fontSize!;
      }

      final type = FcLook(design).theme.type;
      expect(await sizeOf('Good day', 1), type.hero.fontSize);
      expect(await sizeOf('Good day', 2), type.hero.fontSize);
      expect(await sizeOf('Goedemiddag', 1), type.hero.fontSize);
      expect(await sizeOf('Goedemiddag', 2), type.title.fontSize);
    }
  });
}
