import 'package:fc_design/src/foundation/direction.dart';
import 'package:fc_design/src/foundation/names_in_order.dart';
import 'package:fc_design/src/foundation/whole_words.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the signs of a name stay at their side', () {
    for (final (text, marked) in [
      ('@molty_bot', '|@molty_bot|'),
      ('-1009911', '|-1009911|'),
      ('1×', '|1×|'),
      ('123456789:AAE…', '|123456789:AAE…|'),
      ('sk-ant-…', '|sk-ant-…|'),
      ('+34 600 000 000', '|+34 600 000 000|'),
      ('أرسل /newbot.', 'أرسل |/newbot|.'),
      ('(@molty_bot)', '(|@molty_bot|)'),
    ]) {
      expect(withNamesInOrder(text).replaceAll('\u200E', '|'), marked);
    }
  });

  test('what needs no mark stays the very same', () {
    for (final text in [
      'مرحبا',
      'Molty…',
      '10:00 ص',
      '9:00 – 10:00',
      '192.168.1.20',
      '12/3/2025',
      'a - b',
    ]) {
      expect(withNamesInOrder(text), same(text));
    }
  });

  /// The characters of the only text, from left to right.
  String seen(WidgetTester tester) {
    final paragraph = tester.renderObject<RenderParagraph>(
      find.byType(RichText),
    );
    final text = paragraph.text.toPlainText(includeSemanticsLabels: false);
    final places = <(double, String)>[];
    for (var at = 0; at < text.length; at++) {
      final box = paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: at, extentOffset: at + 1),
          )
          .firstOrNull;
      if (box != null && box.right - box.left > 1) {
        places.add((box.left, text[at]));
      }
    }
    places.sort((a, b) => a.$1.compareTo(b.$1));
    return places.map((place) => place.$2).join();
  }

  testWidgets('a name looks the same in every direction', (tester) async {
    final semantics = tester.ensureSemantics();
    for (final text in ['@molty_bot', '-1009911', '1×', '123456789:AAE…']) {
      for (final direction in TextDirection.values) {
        for (final shown in [
          WholeWords(text),
          NaturalText.label(text),
          Builder(
            builder: (context) => Text.rich(
              wholeWordsIn(context, DefaultTextStyle.of(context).style, text),
            ),
          ),
        ]) {
          await tester.pumpFc(
            Directionality(
              key: UniqueKey(),
              textDirection: direction,
              child: Center(child: shown),
            ),
          );
          expect(seen(tester), text, reason: '$direction ${shown.runtimeType}');
          // Who listens, searches or copies gets no marks.
          expect(find.text(text), findsOneWidget);
          expect(find.bySemanticsLabel(text), findsOneWidget);
        }
      }
    }
    semantics.dispose();
  });
}
