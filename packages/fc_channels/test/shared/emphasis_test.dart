import 'package:fc_channels/src/shared/markdown.dart';
import 'package:fc_channels/src/shared/rich_text.dart';
import 'package:test/test.dart';

/// The text with each span as `style:words`.
List<String> spans(RichText rich) => [
  for (final span in rich.spans)
    '${span.style.name}:${rich.text.substring(span.start, span.end)}',
];

void main() {
  test('bold words next to a mark need no space', () {
    for (final (source, bold) in const [
      ('**注意：**请带雨伞。', '注意：'),
      ('- **时间：**8点', '时间：'),
      ('**「重要」**です。', '「重要」'),
      ('**서울(Seoul)**은 비', '서울(Seoul)'),
      ('这是**“重点”**内容', '“重点”'),
      ('手机**（新）**很好', '（新）'),
      ('**重点👍**是', '重点👍'),
      ('**Note:**text', 'Note:'),
      ('**Done.**Next', 'Done.'),
      ('**Precio:** 10 €', 'Precio:'),
    ]) {
      final rich = parseMarkdown(source);
      expect(rich.text, isNot(contains('*')));
      expect(spans(rich), ['bold:$bold']);
    }
    expect(spans(parseMarkdown('~~「旧」~~新||（秘）||的')), [
      'strikethrough:「旧」',
      'spoiler:（秘）',
    ]);
    expect(spans(parseMarkdown('**好****大**')), ['bold:好', 'bold:大']);
    final inside = parseMarkdown('*重要：**雨伞**也*带 ***注：***请');
    expect(inside.text, '重要：雨伞也带 注：请');
    expect(
      spans(inside),
      unorderedEquals(['italic:重要：雨伞也', 'bold:雨伞', 'bold:注：', 'italic:注：']),
    );
  });

  for (final source in const [
    '(x+1)**2 + (y+1)**2',
    'f(**a) and g(**b)',
    '2**(x+1) and 3**(y+1)',
    'x**2 and 2 ** 3',
    '**/*.dart',
    'lib/**a and test/**b',
    '*注意：*请',
  ]) {
    test('two signs that are no style stay in "$source"', () {
      final rich = parseMarkdown(source);
      expect(rich.text, source);
      expect(rich.spans, isEmpty);
    });
  }
}
