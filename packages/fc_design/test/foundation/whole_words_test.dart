import 'package:fc_design/src/foundation/direction.dart';
import 'package:fc_design/src/foundation/whole_words.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const _korean = '에이전트가 이 휴대폰의 캘린더와 연락처를 사용할 수 있게 허용합니다.';
const _japanese = 'このスマートフォンのカレンダーをエージェントが使えるようにします。';

/// The words at both sides of every end of a line.
List<(String, String)> _breaks(WidgetTester tester) {
  final paragraph = tester.renderObject<RenderParagraph>(find.byType(RichText));
  final text = paragraph.text.toPlainText(includeSemanticsLabels: false);
  final found = <(String, String)>[];
  var top = double.negativeInfinity;
  for (var index = 0; index < text.length; index++) {
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: index, extentOffset: index + 1),
    );
    if (boxes.isEmpty || boxes.first.right - boxes.first.left < 1) continue;
    if (boxes.first.top > top + 8 && index > 0) {
      found.add((text.substring(0, index), text.substring(index)));
    }
    top = boxes.first.top;
  }
  return found;
}

void main() {
  test('text in most languages stays the very same', () {
    for (final text in [
      '',
      'Hello',
      'Привет, мир',
      'مرحبا بالعالم',
      'नमस्ते 1',
    ]) {
      expect(identical(withWholeWords(text), text), isTrue, reason: text);
    }
    expect(withWholeWords('Lobster 🦞'), 'Lobster 🦞');
  });

  test('joins the syllables of a word and its particle, not two words', () {
    String shown(String text) => withWholeWords(text).replaceAll('\u2060', '+');
    expect(shown('새 채팅'), '새 채+팅');
    expect(shown('Molty가'), 'Molty+가');
    expect(shown('“답”을'), '“답”+을');
    expect(shown('10분'), '10+분');
    // A slash is a good place to end a line.
    expect(shown('키/모델'), '키/모+델');
  });

  testWidgets('a line in Korean ends between two words', (tester) async {
    await tester.runAsync(loadFcScripts);
    final texts = {
      'a text': const NaturalText(_korean),
      'a part of a text': Builder(
        builder: (context) => Text.rich(
          wholeWordsIn(DefaultTextStyle.of(context).style, _korean),
        ),
      ),
    };
    for (final MapEntry(key: name, value: text) in texts.entries) {
      var broken = 0;
      for (var width = 120.0; width < 420; width += 7) {
        await tester.pumpFc(
          Center(
            key: ValueKey((name, width)),
            child: SizedBox(width: width, child: text),
          ),
        );
        final breaks = _breaks(tester);
        if (breaks.isNotEmpty) broken++;
        for (final (before, after) in breaks) {
          expect(before, endsWith(' '), reason: '$name: $before|$after');
        }
      }
      expect(broken, greaterThan(15), reason: name);
    }
  });

  testWidgets('no line begins with the dot between two facts', (tester) async {
    const facts = 'One account for hundreds of models · Free to try · No card';
    var ends = 0;
    for (var width = 120.0; width < 420; width += 7) {
      await tester.pumpFc(
        Center(
          key: ValueKey(width),
          child: SizedBox(width: width, child: const NaturalText(facts)),
        ),
      );
      expect(find.text(facts), findsOneWidget);
      for (final (before, after) in _breaks(tester)) {
        expect(after.trimLeft(), isNot(startsWith('·')), reason: '$width');
        if (before.endsWith('· ')) ends++;
      }
    }
    expect(ends, greaterThan(5));
  });

  testWidgets('the last line of Japanese is more than a syllable', (
    tester,
  ) async {
    await tester.runAsync(loadFcScripts);
    var broken = 0;
    for (var width = 120.0; width < 420; width += 7) {
      await tester.pumpFc(
        Center(
          key: ValueKey(width),
          child: SizedBox(width: width, child: const NaturalText(_japanese)),
        ),
      );
      final breaks = _breaks(tester);
      if (breaks.isEmpty) continue;
      broken++;
      final last = breaks.last.$2.replaceAll('\u2060', '');
      expect(last.length, greaterThanOrEqualTo(4), reason: '$width');
    }
    expect(broken, greaterThan(15));
  });

  testWidgets('who listens or copies gets the text as it was written', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpFc(const Center(child: WholeWords(_korean)));
    expect(find.bySemanticsLabel(_korean), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpFc(
      Center(
        child: SelectionContainer(
          delegate: _NoSelection(),
          child: const WholeWords(_korean),
        ),
      ),
    );
    expect(find.text(_korean), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a text is found by the words it was given', (tester) async {
    for (final text in [_korean, _japanese]) {
      await tester.pumpFc(Center(key: ValueKey(text), child: WholeWords(text)));
      expect(find.text(text), findsOneWidget);
    }
  });

  testWidgets('the joiners take no room', (tester) async {
    await tester.runAsync(loadFcScripts);
    const style = TextStyle(fontSize: 17, letterSpacing: -0.43);
    Future<double> width(Widget text) async {
      await tester.pumpFc(
        Center(
          key: UniqueKey(),
          child: SizedBox(width: 4000, child: Row(children: [text])),
        ),
      );
      return tester
          .renderObject<RenderParagraph>(find.byType(RichText))
          .getMaxIntrinsicWidth(double.infinity);
    }

    for (final text in ['에이전트가', _korean, _japanese]) {
      expect(withWholeWords(text), isNot(text));
      expect(
        await width(WholeWords(text, style: style)),
        closeTo(await width(Text(text, style: style)), 0.5),
      );
    }
  });
}

final class _NoSelection extends StaticSelectionContainerDelegate {}
