import 'dart:math';

import 'package:fc_channels/src/shared/markdown.dart';
import 'package:fc_channels/src/shared/rich_text.dart';
import 'package:fc_channels/src/shared/split.dart';
import 'package:fc_channels/src/telegram/telegram_entities.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

/// The text with each span as `style:words`.
List<String> spans(RichText rich) => [
  for (final span in rich.spans)
    '${span.style.name}:${rich.text.substring(span.start, span.end)}',
];

/// Splits no surrogate pair.
bool isWellFormed(String text) {
  final units = text.codeUnits;
  for (var i = 0; i < units.length; i++) {
    final high = units[i] >= 0xd800 && units[i] <= 0xdbff;
    final low = units[i] >= 0xdc00 && units[i] <= 0xdfff;
    if (low) return false;
    if (!high) continue;
    if (++i >= units.length || units[i] < 0xdc00 || units[i] > 0xdfff) {
      return false;
    }
  }
  return true;
}

void main() {
  group('markdown', () {
    test('nested emphasis, strike and spoiler', () {
      final rich = parseMarkdown('***both*** and **a _b_ c** ~~no~~ ||hush||');
      expect(rich.text, 'both and a b c no hush');
      expect(
        spans(rich),
        unorderedEquals([
          'italic:both',
          'bold:both',
          'bold:a b c',
          'italic:b',
          'strikethrough:no',
          'spoiler:hush',
        ]),
      );
    });

    for (final plain in [
      '2 * 3 * 4 = 24',
      'snake_case_name and __init__.py'.replaceFirst('__init__', 'init'),
      'an unclosed **bold',
      'a lone ` backtick',
      '[not a link] (spaced)',
      'https://e.test/a_b_c?x=*y*',
      'cost ~5 or ~10',
      'a || b',
      '<thinking> is not HTML we interpret </thinking>',
      'C:\\Users\\name',
    ]) {
      test('keeps "$plain" as written', () {
        final rich = parseMarkdown(plain);
        expect(rich.text, plain);
        expect(rich.spans, isEmpty);
      });
    }

    test('code is verbatim', () {
      final rich = parseMarkdown(
        'run `a_**b**` then\n\n```sh\nls *.txt  # **x**\n  indented\n```\nok',
      );
      expect(
        rich.text,
        'run a_**b** then\n\nls *.txt  # **x**\n  indented\nok',
      );
      expect(spans(rich), [
        'code:a_**b**',
        'pre:ls *.txt  # **x**\n  indented',
      ]);
      expect(rich.spans.last.detail, 'sh');
    });

    test('a block the model never closed runs to the end', () {
      final rich = parseMarkdown('```\nstill code\n\nmore');
      expect(spans(rich), ['pre:still code\n\nmore']);
    });

    test('headings, lists, quotes and rules', () {
      final rich = parseMarkdown(
        '# Title #\n\n- one\n- [x] done\n- [ ] open\n\n> said\n> > deeper\n\n---',
      );
      expect(
        rich.text,
        'Title\n\n• one\n☑ done\n☐ open\n\nsaid\ndeeper\n\n───',
      );
      expect(spans(rich), ['bold:Title', 'quote:said\ndeeper']);
    });

    test('a table keeps the addresses of its links', () {
      final rich = parseMarkdown(
        '| a | b |\n| :-- | --: |\n| [docs](https://e.test/d) | **x** |',
      );
      expect(rich.text, contains('docs (https://e.test/d) | x'));
    });

    test('text behind an unfinished fence is not taken for a language', () {
      expect(parseMarkdown('```two words').text, 'two words');
      final code = parseMarkdown('``` dart title\nx\n```');
      expect((code.text, code.spans.single.detail), ('x', 'dart'));
    });

    test('a table becomes aligned code', () {
      final rich = parseMarkdown('| a | **bb** |\n|---|:-:|\n| 1234 | 2 |');
      expect(rich.text, 'a    | bb\n-----+---\n1234 | 2');
      expect(spans(rich), ['pre:${rich.text}']);
    });

    test('a line break of HTML breaks the line, but not in code', () {
      for (final tag in ['<br>', '<br/>', '<BR />', '<br>\n']) {
        expect(parseMarkdown('**Mon**${tag}Tue').text, 'Mon\nTue');
      }
      expect(parseMarkdown(r'`a<br>b` \<br>').text, 'a<br>b <br>');
      expect(parseMarkdown('a<br>\n\n<br>\n\nb').text, 'a\n\nb');
      expect(
        parseMarkdown('| a | b |\n|---|---|\n| 5 €<br>a month | 2 |').text,
        'a           | b\n------------+--\n5 € a month | 2',
      );
    });

    test('a link with parentheses and a title', () {
      final rich = parseMarkdown('[wiki](https://e.test/A_(b) "Title")');
      expect(rich.text, 'wiki');
      expect(rich.spans.single.detail, 'https://e.test/A_(b)');
    });

    test('a link Telegram would not open keeps its address', () {
      final rich = spellOutLinks(parseMarkdown('[**see**](./docs) now'));
      expect(rich.text, 'see (./docs) now');
      expect(spans(rich), ['bold:see']);
    });

    test('code is taken out of the styles around it', () {
      final rich = parseMarkdown('**run `ls` now**');
      final entities = telegramEntities(rich);
      expect([
        for (final e in entities) (e['type'], e['offset'], e['length']),
      ], unorderedEquals([('bold', 0, 4), ('code', 4, 2), ('bold', 6, 4)]));
    });

    test('hostile and random input never fails and keeps every letter', () {
      const pieces = [
        '*', '**', '_', '__', '~~', '||', '`', '```', '[', ']', '(', ')', //
        '<', '>', '#', '-', '|', '\\', '\n', '\n\n', ' ', 'ab', 'é', '👍🏽',
        'https://', '!', ':',
      ];
      final random = Random(7);
      for (var round = 0; round < 1500; round++) {
        final source = [
          for (var i = random.nextInt(40); i > 0; i--)
            pieces[random.nextInt(pieces.length)],
        ].join();
        final rich = spellOutLinks(parseMarkdown(source));
        for (final part in splitRichText(rich, limit: 40)) {
          expect(part.length, inInclusiveRange(1, 40), reason: source);
          expect(isWellFormed(part.text), isTrue, reason: source);
          for (final e in telegramEntities(part)) {
            final offset = e['offset']! as int;
            final length = e['length']! as int;
            expect(length, greaterThan(0), reason: source);
            expect(offset, greaterThanOrEqualTo(0), reason: source);
            expect(offset + length, lessThanOrEqualTo(part.length));
          }
        }
      }
      // Would take minutes if pairing looked back without bound.
      final watch = Stopwatch()..start();
      parseMarkdown('a *' * 20000);
      parseMarkdown('[' * 20000);
      parseMarkdown('` `` ' * 4000);
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    });
  });

  test('no word is lost, however the marks around it are broken', () {
    const marks = [
      '*',
      '**',
      '***',
      '_',
      '__',
      '~~',
      '||',
      '`',
      '``',
      '\n```\n',
      '\n```dart\n', //
      '\n~~~\n',
      '[',
      ']',
      '](',
      ')',
      '](https://e.test/a(b)_c_',
      '<',
      '>',
      '![',
      r'\',
      r'\|',
      '\n',
      '\n\n',
      '\n> ',
      '\n>> ',
      '\n# ',
      ' ##',
      '\n- ',
      '\n  * ',
      '\n- [ ] ',
      '\n1. ',
      '\n---\n',
      ' | ',
      '\n|---|:-:|\n',
      '|',
      ' ',
      '\t',
      '👨‍👩‍👧',
      '👍🏽',
      '<br>',
      'e\u0301', 'שלום', '\u202e', '\r\n',
    ];
    final random = Random(42);
    for (var round = 0; round < 4000; round++) {
      final words = <String>[];
      final source = StringBuffer();
      for (var i = random.nextInt(30); i > 0; i--) {
        source.write(marks[random.nextInt(marks.length)]);
        // Behind a fence stands the language, behind an address the title.
        final last = source.toString().split('\n').last;
        if (random.nextBool() &&
            !RegExp(r'^ {0,3}(```|~~~)').hasMatch(last) &&
            !last.contains('https:')) {
          words.add('w${words.length}x');
          source.write(words.last);
        }
      }
      final parts = splitRichText(
        spellOutLinks(parseMarkdown('$source')),
        limit: 30 + random.nextInt(40),
      );
      final all = parts.map((part) => part.text).join();
      for (final word in words) {
        expect(all, contains(word), reason: '$source'.replaceAll('\n', r'\n'));
      }
    }
  });

  test('100,000 characters of anything are read and split in time', () {
    const size = 100000;
    for (final piece in [
      '[',
      '![',
      '*',
      '_',
      '`',
      '|',
      '~',
      '>',
      '#',
      '-',
      ' ',
      '\t',
      r'\',
      '(', //
      '<',
      '\n',
      'h',
      'x',
      '👍🏽',
      '👨‍👩‍👧‍👦\u200d',
      'a *',
      '*a',
      '**a** ',
      '` `` ',
      '[a](',
      '[a](b) ',
      '[[a]',
      '# ',
      '- ',
      '> ',
      '| ',
      '|-',
      '|-|\n',
      'a|b\n',
      '~~a~~',
      'http://.',
      '<http://a',
      'a<br>',
      '```\n',
      '**a _b_ `c`** ',
      'word ',
      '\u202eשלום ',
    ]) {
      for (final (before, after) in [
        ('', ''),
        ('```', '`'),
        ('~~~', '`'),
        ('# ', 'x'),
        ('|a\n|', 'x'),
        ('- - ', 'x'),
      ]) {
        final source = '$before${piece * (size ~/ piece.length)}$after';
        final watch = Stopwatch()..start();
        final rich = spellOutLinks(parseMarkdown(source));
        for (final part in splitRichText(rich, limit: 4096)) {
          expect(part.length, lessThanOrEqualTo(4096));
          expect(isWellFormed(part.text), isTrue);
          telegramEntities(part);
        }
        expect(
          watch.elapsed,
          // Reading any line twice as often as it is long takes minutes.
          lessThan(const Duration(seconds: 10)),
          reason: '$before...${piece.trim()}...$after',
        );
      }
    }
  });

  group('split', () {
    test('prefers the end of a paragraph, then of a line, then a word', () {
      List<String> cut(String text) => [
        for (final part in splitRichText(RichText(text), limit: 12)) part.text,
      ];
      expect(cut('aaaaa\nb\n\ncccccc'), ['aaaaa\nb', 'cccccc']);
      expect(cut('aaaaaaa\nbbbbbbb'), ['aaaaaaa', 'bbbbbbb']);
      expect(cut('aaaaaaa bbbbbbb'), ['aaaaaaa', 'bbbbbbb']);
      expect(cut('abcdefghijklmnop'), ['abcdefghijkl', 'mnop']);
    });

    test('keeps a styled word whole', () {
      final rich = parseMarkdown('aaaa bbbb **cccc dddd** eeee');
      final parts = splitRichText(rich, limit: 16);
      expect(parts.map((p) => p.text), ['aaaa bbbb', 'cccc dddd eeee']);
      expect(spans(parts.last), ['bold:cccc dddd']);
    });

    test('moves a code block that fits and cuts a longer one by lines', () {
      final rich = parseMarkdown(
        'intro text here\n```py\nline one\nline two\n```',
      );
      final parts = splitRichText(rich, limit: 24);
      expect(parts.map((p) => p.text), [
        'intro text here',
        'line one\nline two',
      ]);
      expect(parts.last.spans.single.detail, 'py');

      final long = splitRichText(
        parseMarkdown('```\n${List.filled(6, '  step();').join('\n')}\n```'),
        limit: 25,
      );
      expect(long, hasLength(3));
      for (final part in long) {
        expect(part.text, '  step();\n  step();');
        expect(spans(part), ['pre:${part.text}']);
      }
    });

    test('never splits a character', () {
      final family = '👨‍👩‍👧 👍🏽 ' * 20;
      for (var limit = 8; limit < 20; limit++) {
        final parts = splitRichText(RichText('x$family'), limit: limit);
        for (final part in parts) {
          expect(isWellFormed(part.text), isTrue);
          expect(part.text.endsWith('\u200d'), isFalse);
          expect(part.text.startsWith('\u200d'), isFalse);
        }
      }
      final solid = splitRichText(RichText('a${'👍' * 10}'), limit: 4);
      expect(solid.every((p) => isWellFormed(p.text)), isTrue);
      expect(solid.map((p) => p.text).join(), 'a${'👍' * 10}');
    });

    test('keeps at most as many styled ranges as allowed', () {
      final rich = parseMarkdown(List.filled(30, '**x**').join(' '));
      final parts = splitRichText(rich, limit: 4096, maxSpans: 10);
      expect(parts, hasLength(3));
      expect(parts.every((p) => p.spans.length == 10), isTrue);
    });

    test('entities count UTF-16 code units', () {
      final part = parseMarkdown('👍 **b**');
      expect(telegramEntities(part).single, <String, Object?>{
        'type': 'bold',
        'offset': 3,
        'length': 1,
      });
      expect(canonicalJson(telegramEntities(part)), isNotEmpty);
    });
  });
}
