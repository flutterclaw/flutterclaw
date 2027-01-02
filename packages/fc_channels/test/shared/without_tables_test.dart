import 'dart:math';

import 'package:fc_channels/src/shared/markdown.dart';
import 'package:fc_channels/src/shared/markdown_split.dart';
import 'package:test/test.dart';

void main() {
  test('a small table becomes an aligned block', () {
    expect(
      withoutTables(
        'Two:\n| Hotel | Price |\n|---|--:|\n| **Sol** | 80 |\n'
        '| Luna | 95<br>quiet |\nDone',
      ),
      'Two:\n\n```\nHotel | Price\n------+---------\nSol   | 80\n'
      'Luna  | 95 quiet\n```\n\nDone',
    );
  });

  test('a wide table becomes a list with the headings of its columns', () {
    expect(
      withoutTables(
        '| **Hotel** | Price | |\n'
        '|---|---|---|\n'
        '| **Sol** | 80 € a night with breakfast | [map](https://e.test/a) |\n'
        r'| `a \| b` | 95 €<br>quiet | | more |'
        '\n| | x |',
      ),
      '**Hotel: Sol**\n'
      '- Price: 80 € a night with breakfast\n'
      '- [map](https://e.test/a)\n'
      '\n'
      '**Hotel: `a | b`**\n'
      '- Price: 95 €\n'
      '  quiet\n'
      '- more\n'
      '\n'
      '**Hotel:**\n'
      '- Price: x',
    );
  });

  test('what a code block would spoil becomes a list', () {
    for (final cell in ['東京', '✅ 👍', '<@123>', r'\`\`\`']) {
      expect(
        withoutTables('| a | b |\n|---|---|\n| $cell | 2 |'),
        '**a: $cell**\n- b: 2',
      );
    }
  });

  test('a table in a quote stays in it', () {
    expect(
      withoutTables('> see\n> | a | b |\n> |---|---|\n> | 1 | 2 |\n>> x<br>y'),
      '> see\n> \n> ```\n> a | b\n> --+--\n> 1 | 2\n> ```\n> \n> > x\n> > y',
    );
  });

  test('everything else stays as it is', () {
    for (final text in [
      '```\n| a | b |\n|---|---|\n| <br> | 2 |\n```',
      '````md\n```\n| a | b |\n|---|---|\n````',
      '```\n| a | b |\n|---|---|',
      'run `a | b` or `x<br>y`',
      'a | b\nc | d',
      '>>> all of it\n| and this',
      '>no space\n# Title\n\n\n- [ ] x\n---\n||secret||',
      '',
    ]) {
      expect(withoutTables(text), text);
    }
  });

  test('every part of a long table has the headings', () {
    String rows(String cell) => [
      'Before that, a line. ' * 30,
      '| Name | Price |',
      '|---|---|',
      for (var i = 100; i < 400; i++) '| n$i | $cell$i |',
    ].join('\n');
    for (final part in splitMarkdown(withoutTables(rows('p')), 2000).skip(1)) {
      expect(part, startsWith('```\nName | Price\n-----+------\nn'));
      expect(part, endsWith('\n```'));
    }
    final wide = splitMarkdown(withoutTables(rows('p' * 30)), 2000);
    expect(wide.length, greaterThan(5));
    for (final part in wide.skip(1)) {
      expect(part, startsWith('**Name: n'));
      expect(part.split('\n').last, startsWith('- Price: '));
    }
  });

  test('no word is lost', () {
    const marks = [
      ' | ', '\n|---|---|\n', '\n| ', ' |\n', '**', '`', '\n```\n', '\n', //
      '\n\n', '\n> ', '\n> |', '\n> |-|-|', '<br>', r'\|', r'\', ' ', '東',
    ];
    final random = Random(7);
    for (var round = 0; round < 4000; round++) {
      final source = StringBuffer();
      final words = <String>[];
      for (var i = random.nextInt(30); i > 0; i--) {
        source.write(marks[random.nextInt(marks.length)]);
        if (random.nextBool()) {
          words.add('w${words.length}x');
          source.write(words.last);
        }
      }
      final text = withoutTables('$source');
      for (final word in words) {
        expect(text, contains(word), reason: '$source'.replaceAll('\n', r'\n'));
      }
    }
  });
}
