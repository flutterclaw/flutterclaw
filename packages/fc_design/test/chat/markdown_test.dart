import 'package:fc_design/fc_design.dart';
import 'package:fc_design/src/chat/markdown/blocks.dart';
import 'package:fc_design/src/chat/markdown/parser.dart';
import 'package:fc_design/src/material/step_clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;

import 'samples.dart';
import 'support.dart';

String html(List<ParsedBlock> blocks) => [
  for (final parsed in blocks)
    parsed.block.kind == MarkdownBlockKind.code
        ? '<code ${parsed.block.language}>${parsed.block.source}</code>'
        : parsed.block.kind == MarkdownBlockKind.math
        ? '<math>${parsed.block.source}</math>'
        : md.renderToHtml(parsed.nodes),
].join('\n');

List<ParsedBlock> parse(String text) =>
    (MarkdownDocument()..update(text, streaming: false)).closed;

/// What is shown after [text] has arrived and more will follow.
String open(String text) {
  final document = MarkdownDocument()..update(text, streaming: true);
  return html([...document.closed, ...document.tail]);
}

/// Bold words without spaces around them, as these languages write them.
const _unspaced = '''
**注意：**请带雨伞。这是**“重点”**内容，**不是**别的。

- **时间：**8点，*地点：**车站**和酒店*
- **「重要」**です。**東京（とうきょう）**は晴れ、~~「雨」~~雪。
- **서울(Seoul)**은 비가 옵니다.

**Note:**text and ***注意：***请。
''';

void main() {
  testWidgets('a code for half of a character is drawn', (tester) async {
    await tester.pumpChat(
      const FcMarkdown(text: 'A &#xD83D; and `code &#xD83D;` and **b\uDE00**'),
    );
    expect(tester.takeException(), isNull);
  });

  group('blocks', () {
    test('items count on, whatever number is written', () {
      final blocks = parse('1. a\n1. b\n\n   ```sh\n   ls\n   ```\n1. c\n');
      expect(blocks.map((b) => b.block.number), [1, 2, 3]);
      expect(blocks.map((b) => b.block.kind).toSet(), {MarkdownBlockKind.item});
      expect(html(blocks), contains('<code class="language-sh">ls'));
    });

    test('a fence inside of a fence stays code', () {
      final blocks = parse('````md\n```dart\nx\n```\n````\nafter');
      expect(blocks, hasLength(2));
      expect(blocks.first.block.source, '```dart\nx\n```');
      expect(blocks.first.block.language, 'md');
    });

    test('links find definitions that come later', () {
      final document = MarkdownDocument()
        ..update('See [the docs][d].\n\nMore.\n\n', streaming: true);
      expect(html(document.closed), isNot(contains('href')));
      document.update(
        'See [the docs][d].\n\nMore.\n\n[d]: https://x.y\n\nEnd',
        streaming: false,
      );
      expect(html(document.closed), contains('href="https://x.y"'));
    });

    test('bold words next to a mark need no space', () {
      for (final (text, bold) in const [
        ('**注意：**请带雨伞。', '注意：'),
        ('**时间：**8点', '时间：'),
        ('**「重要」**です。', '「重要」'),
        ('**서울(Seoul)**은 비', '서울(Seoul)'),
        ('这是**“重点”**内容', '“重点”'),
        ('手机**（新）**很好', '（新）'),
        ('**Note:**text', 'Note:'),
        ('**Done.**Next', 'Done.'),
        ('**Precio:** 10 €', 'Precio:'),
      ]) {
        expect(html(parse(text)), contains('<strong>$bold</strong>'));
        expect(open(text), contains('<strong>$bold</strong>'));
      }
      expect(html(parse('~~「旧」~~新')), contains('<del>「旧」</del>'));
      expect(
        html(parse('*重要：**雨伞**也*带')),
        contains('<em>重要：<strong>雨伞</strong>也</em>'),
      );
    });

    test('two signs in code, sums and file names stay', () {
      for (final text in const [
        '(x+1)**2 + (y+1)**2',
        'f(**a) and g(**b)',
        '2**(x+1) and 3**(y+1)',
        'x**2 and 2 ** 3',
        '**/*.dart',
        'lib/**a and test/**b',
        '*注意：*请',
      ]) {
        expect(html(parse(text)), '<p>$text</p>');
      }
      expect(html(parse('`**注：**请`')), '<p><code>**注：**请</code></p>');
    });

    test('money is not a formula', () {
      expect(html(parse(r'It costs $5 and $6.')), isNot(contains('fc-math')));
      expect(html(parse(r'So $a^2 + b^2$ it is.')), contains('fc-math'));
      expect(html(parse(r'So \(a^2\) it is.')), contains('fc-math'));
    });

    test('html is text, except for a few harmless tags', () {
      final blocks = parse('<script>alert(1)</script>\n\na <b>b</b>');
      expect(blocks.first.nodes.single, isA<md.Text>());
      expect(html(blocks), contains('<fc-html name="b" />b'));
    });

    test('Windows line ends', () {
      final blocks = parse('# A\r\n\r\ntext\r\n\r\n```\r\ncode\r\n```\r\n');
      expect(blocks, hasLength(3));
      expect(blocks.last.block.source, 'code');
    });
  });

  group('while text arrives', () {
    test('nothing that is not closed shows its markers', () {
      expect(open('Some **bold te'), contains('<strong>bold te</strong>'));
      expect(open('Some *ital'), contains('<em>ital</em>'));
      expect(open('Run `flutter ru'), contains('<code>flutter ru</code>'));
      expect(open('A ~~old pri'), contains('<del>old pri</del>'));
      expect(open('See [the do'), isNot(contains('[')));
      expect(open('See [the docs](https://exa'), isNot(contains('https')));
      expect(open('Look ![a pict'), isNot(contains('![')));
      expect(open('Text\n\n``'), isNot(contains('`')));
      expect(open('Text\n\n```dart\nvoid ma'), contains('<code dart>void ma'));
      expect(open('Text\n\n| a | b |'), isNot(contains('|')));
      expect(open('Text\n\n| a | b |\n|--'), isNot(contains('--')));
      expect(open('Text\n\n| a | b |\n|---|---|\n| 1'), contains('<table>'));
      expect(open('Text\n\n#'), isNot(contains('#')));
      expect(open('Text\n\n-'), isNot(contains('-')));
      expect(open('Text\n\n- [ '), isNot(contains('[')));
      expect(open(r'So $a^'), isNot(contains(r'$')));
    });

    for (final (name, text) in const [
      ('an answer', technicalAnswer),
      ('everything there is', markdownZoo),
      ('Arabic', arabicAnswer),
      ('Chinese, Japanese and Korean', _unspaced),
    ]) {
      test('$name is complete at the end, however it was cut', () {
        final whole = html(parse(text));
        for (final step in [1, 7, 64]) {
          final document = MarkdownDocument();
          for (var end = step; end < text.length; end += step) {
            document.update(text.substring(0, end), streaming: true);
          }
          document.update(text, streaming: false);
          expect(html(document.closed), whole, reason: 'steps of $step');
        }
      });

      test('$name never shows markers', () {
        final document = MarkdownDocument();
        // What is left when the text of everything but code has its markers
        // removed. A `*` or a fence is never part of these samples otherwise.
        final marker = RegExp(r'\*\*|~~|```|\]\(|\|\s*-|^#+ ', multiLine: true);
        for (var end = 1; end <= text.length; end++) {
          document.update(text.substring(0, end), streaming: end < text.length);
          for (final parsed in document.tail) {
            final shown = parsed.nodes.map((node) => node.textContent).join();
            expect(marker.hasMatch(shown), isFalse, reason: 'at $end: $shown');
          }
        }
      });
    }

    test('a closed block is parsed once', () {
      final document = MarkdownDocument();
      final text = 'A paragraph.\n\n' * 200;
      for (var end = 10; end < text.length; end += 10) {
        document.update(text.substring(0, end), streaming: true);
      }
      final before = document.parses;
      document.update('${text}And', streaming: true);
      expect(document.parses - before, lessThan(4));
    });
  });

  group('the stream of a reply', () {
    testWidgets('shows the first words at once, then keeps its pace', (
      tester,
    ) async {
      final stream = FcReplyStream();
      final seen = <String>[];
      stream.addListener(() => seen.add(stream.text));
      stream.add('Hello');
      expect(seen, ['Hello']);
      stream.add(' my');
      stream.add(' friend');
      expect(seen, ['Hello']);
      await tester.pump(const Duration(milliseconds: 125));
      expect(seen.last, 'Hello my friend');
      await tester.pump(const Duration(milliseconds: 125));
      expect(seen, hasLength(2));
      expect(StepClock.instance.isRunning, isFalse);
      stream.add('!');
      stream.finish();
      expect(seen.last, 'Hello my friend!');
      expect(stream.done, isTrue);
      stream.dispose();
    });
  });
}
