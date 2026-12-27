import 'dart:convert';
import 'dart:math';

import 'package:fc_channels/src/shared/markdown_split.dart';
import 'package:test/test.dart';

void main() {
  test('short text stays whole and blank text yields nothing', () {
    expect(splitMarkdown('hello', 100), ['hello']);
    expect(splitMarkdown('', 100), isEmpty);
    expect(splitMarkdown(' \n ', 100), isEmpty);
  });

  test('cuts on paragraphs, then lines, then words', () {
    final a = 'a' * 60;
    final b = 'b' * 60;

    expect(splitMarkdown('$a\n\n$b', 100), [a, b]);
    expect(splitMarkdown('$a\n$b', 100), [a, b]);
    expect(splitMarkdown('$a $b', 100), [a, b]);
  });

  test('keeps an emoji made of several together', () {
    final parts = splitMarkdown('👨‍👩‍👧' * 30, 64);

    expect(parts, everyElement(startsWith('👨')));
    expect(parts, everyElement(endsWith('👧')));
  });

  test('never splits a surrogate pair', () {
    final text = 'x${'😀' * 100}';

    final parts = splitMarkdown(text, 64);

    expect(parts.join(), text);
    for (final part in parts) {
      expect(part.length, lessThanOrEqualTo(64));
      expect(part.runes, everyElement(isNot(inInclusiveRange(0xd800, 0xdfff))));
    }
  });

  test('closes a code block at the cut and opens it again', () {
    final code = [for (var i = 0; i < 40; i++) 'print($i);'].join('\n');
    final text = 'Here:\n\n```dart\n$code\n```\nDone.';

    final parts = splitMarkdown(text, 120);

    expect(parts.length, greaterThan(2));
    for (final part in parts) {
      expect(part.length, lessThanOrEqualTo(120));
      expect(
        '```'.allMatches(part).length,
        anyOf(0, 2),
        reason: 'unbalanced: $part',
      );
    }
    for (final part in parts.skip(1).take(parts.length - 2)) {
      expect(part, startsWith('```dart\n'));
    }
    final lines = [
      for (final part in parts)
        for (final line in part.split('\n'))
          if (line.startsWith('print')) line,
    ];
    expect(lines.join('\n'), code);
  });

  test('keeps indentation of code across a cut', () {
    final code = [for (var i = 0; i < 20; i++) '    line $i'].join('\n');

    final parts = splitMarkdown('```\n$code\n```', 80);

    for (final part in parts.skip(1)) {
      expect(part, startsWith('```\n    line'));
    }
  });

  test('a line longer than a message is cut and nothing is lost', () {
    final text = '```\n${'z' * 500}\n```';

    final parts = splitMarkdown(text, 100);

    expect(
      parts.map((it) => 'z'.allMatches(it).length).reduce((a, b) => a + b),
      500,
    );
    expect(parts.every((it) => it.length <= 100), isTrue);
  });

  test('every limit holds for mixed Markdown', () {
    final text = [
      for (var i = 0; i < 30; i++)
        'Paragraph $i with some words.\n\n~~~~\ncode $i\n```\nnot a fence\n'
            '~~~~\n',
    ].join();

    for (var limit = 64; limit < 200; limit++) {
      for (final part in splitMarkdown(text, limit)) {
        expect(part.length, lessThanOrEqualTo(limit));
        expect('~~~~'.allMatches(part).length.isEven, isTrue, reason: part);
      }
    }
  });

  test('whatever is cut, limits hold and nothing is lost', () {
    const marks = [
      '\n```\n',
      '\n```dart\n',
      '\n````\n',
      '\n~~~\n',
      '```',
      '`',
      '~~~~',
      '\n', //
      '\n\n',
      '\n\n\n',
      ' ',
      '\t',
      '\r\n',
      '| a | b |\n|---|---|\n',
      '**',
      '[a](',
      '👨‍👩‍👧', '👍🏽', 'e\u0301', 'שלום', '\u202e', '    ',
    ];
    // Fences are closed and opened again at a cut.
    Iterable<int> letters(String text) =>
        text.replaceAll(RegExp(r'[`~\s]'), '').runes;
    final random = Random(4);
    for (var round = 0; round < 6000; round++) {
      final source = [
        for (var i = random.nextInt(80); i > 0; i--) ...[
          marks[random.nextInt(marks.length)],
          if (random.nextBool()) 'w${random.nextInt(1000)}x',
        ],
      ].join();
      final limit = 64 + random.nextInt(60);
      final parts = splitMarkdown(source, limit);
      final reason = '$limit ${jsonEncode(source)}';
      for (final part in parts) {
        expect(part.length, lessThanOrEqualTo(limit), reason: reason);
        expect(part.trim(), isNotEmpty, reason: reason);
        expect(isWellFormed(part), isTrue, reason: reason);
      }
      final shown = letters(parts.join()).iterator;
      for (final letter in letters(source)) {
        var isFound = false;
        while (!isFound && shown.moveNext()) {
          isFound = shown.current == letter;
        }
        expect(isFound, isTrue, reason: reason);
      }
    }
  });

  test('100,000 characters of anything are cut in time', () {
    for (final piece in [
      '`',
      '~',
      '```\n',
      '```x\n',
      '\n',
      ' ',
      'x',
      '👍🏽',
      'word ',
      '`\r',
      '~~~ ', //
      '```\ncode\n```\n', '\t', '\u202eשלום',
    ]) {
      final text = piece * (100000 ~/ piece.length);
      final watch = Stopwatch()..start();
      for (final part in splitMarkdown(text, 2000)) {
        expect(part.length, lessThanOrEqualTo(2000));
        expect(isWellFormed(part), isTrue);
      }
      expect(
        watch.elapsed,
        lessThan(const Duration(seconds: 10)),
        reason: piece,
      );
    }
  });
}

bool isWellFormed(String text) =>
    text.runes.every((rune) => rune < 0xd800 || rune > 0xdfff);
