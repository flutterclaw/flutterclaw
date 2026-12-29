import 'dart:math';

import 'package:fc_channels/src/shared/markdown.dart';
import 'package:fc_channels/src/shared/rich_text.dart';
import 'package:fc_channels/src/shared/split.dart';
import 'package:fc_channels/src/shared/written_out.dart';
import 'package:fc_channels/src/signal/signal_styles.dart';
import 'package:test/test.dart';

import 'server_markup.dart';

/// What Signal shows: the text, then its styled words.
List<Object> shown(RichText rich) {
  final (text, styles) = parseStyled(signalMarkup(rich));
  String clean(String part) => part.replaceAll('\u200b', '');
  return [
    clean(text),
    [
      for (final (style, start, length) in styles)
        '$style:${clean(text.substring(start, start + length))}',
    ]..sort(),
  ];
}

List<Object> show(String markdown) =>
    shown(writtenOut(parseMarkdown(markdown)));

void main() {
  test('styles arrive as Signal styles', () {
    expect(show('**b** *i* ~~s~~ ||h|| `c`'), [
      'b i s h c',
      ['BOLD:b', 'ITALIC:i', 'MONOSPACE:c', 'SPOILER:h', 'STRIKETHROUGH:s'],
    ]);
    expect(show('***both***'), [
      'both',
      ['BOLD:both', 'ITALIC:both'],
    ]);
    expect(show('**a _b_** c').last, ['BOLD:a b', 'ITALIC:b']);
    expect(show('```\nx = a * b\n```'), [
      'x = a * b',
      ['MONOSPACE:x = a * b'],
    ]);
  });

  for (final plain in [
    '2 * 3 * 4',
    'about ~5 minutes',
    'a | b || c',
    'one ` tick',
    r'C:\dir\*.txt',
    r'ends with \',
    r'\\server\share',
  ]) {
    test('"$plain" arrives as written', () {
      expect(shown(RichText(plain)), [plain, <String>[]]);
    });
  }

  test('text next to a marker does not swallow it', () {
    for (final (text, start, end) in [
      ('x*y', 2, 3),
      ('*x', 1, 2),
      ('x*', 0, 1),
      ('x*', 0, 2),
      ('|x', 1, 2),
      (r'\x', 1, 2),
      (r'x\y', 0, 2),
    ]) {
      for (final (style, name) in [
        (TextStyleKind.bold, 'BOLD'),
        (TextStyleKind.italic, 'ITALIC'),
        (TextStyleKind.spoiler, 'SPOILER'),
      ]) {
        final rich = RichText(text, [StyleSpan(style, start, end)]);
        expect(shown(rich), [
          text,
          ['$name:${text.substring(start, end)}'],
        ], reason: '$name over $start-$end of $text');
      }
    }
  });

  test('links and quotes are written out', () {
    expect(
      show('see [docs](https://e.test/d) or https://e.test').first,
      'see docs (https://e.test/d) or https://e.test',
    );
    expect(
      show('> see [docs](https://e.test/d)\n>\n> [x](https://e.test/x)').first,
      '> see docs (https://e.test/d)\n> \n> x (https://e.test/x)',
    );
    expect(show('> one\n> **two**'), [
      '> one\n> two',
      ['BOLD:two'],
    ]);
  });

  test('no input loses a character, whatever it is made of', () {
    const pieces = [
      '*', '**', '_', '~', '~~', '|', '||', '`', '```', r'\', '[', ']', //
      '(', ')', '>', '#', '-', ' ', '\n', 'a', 'bc', '👍',
    ];
    final random = Random(11);
    for (var round = 0; round < 3000; round++) {
      final source = [
        for (var i = random.nextInt(30); i > 0; i--)
          pieces[random.nextInt(pieces.length)],
      ].join();
      expect(shown(RichText(source)), [
        source,
        <String>[],
      ], reason: 'plain $source');
      final rich = writtenOut(parseMarkdown(source));
      for (final part in splitRichText(rich, limit: 24)) {
        expect(part.length, lessThanOrEqualTo(24), reason: source);
        expect(shown(part).first, part.text, reason: 'markdown $source');
      }
    }
  });

  test('random nested styles arrive over the same words', () {
    const letters = ['a', '*', '|', r'\', ' ', '~', '`', 'b'];
    const kinds = {
      TextStyleKind.bold: 'BOLD',
      TextStyleKind.italic: 'ITALIC',
      TextStyleKind.strikethrough: 'STRIKETHROUGH',
      TextStyleKind.spoiler: 'SPOILER',
      TextStyleKind.code: 'MONOSPACE',
    };
    final random = Random(3);
    for (var round = 0; round < 3000; round++) {
      final text = [
        for (var i = 1 + random.nextInt(12); i > 0; i--)
          letters[random.nextInt(letters.length)],
      ].join();
      // Each style inside or after the one before, each style once.
      final spans = <StyleSpan>[];
      var start = 0;
      var end = text.length;
      for (final kind in [...kinds.keys]..shuffle(random)) {
        if (end - start < 1 || random.nextBool()) continue;
        final from = start + random.nextInt(end - start);
        final to = from + 1 + random.nextInt(end - from);
        spans.add(StyleSpan(kind, from, to));
        start = from;
        end = to;
      }
      expect(shown(RichText(text, spans)), [
        text,
        [
          for (final span in spans)
            '${kinds[span.style]}:${text.substring(span.start, span.end)}',
        ]..sort(),
      ], reason: '$text $spans -> ${signalMarkup(RichText(text, spans))}');
    }
  });
}
