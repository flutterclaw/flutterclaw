import 'dart:convert';

import 'package:fc_runtime/src/tools/files/edit/diff.dart';
import 'package:fc_runtime/src/tools/files/edit/replace_text.dart';
import 'package:fc_runtime/src/tools/files/edit/text_file.dart';
import 'package:test/test.dart';

/// The file after replacing [old] by [replacement], or the reason why not.
String edit(
  String content,
  String old,
  String replacement, {
  bool replaceAll = false,
}) {
  final file = TextFile.of(content);
  return switch (replaceText(
    file.text,
    old,
    replacement,
    replaceAll: replaceAll,
  )) {
    Replaced(:final edits) => utf8.decode(file.apply(edits).encode()),
    AlreadyReplaced() => 'ALREADY',
    NotReplaced(:final reason) => 'NOT: $reason',
  };
}

void main() {
  const code = '''
void main() {
  final name = 'x';
  if (name.isEmpty) {
    print("hello");
  }
}
''';

  test('replaces exact text and nothing else', () {
    expect(
      edit(code, "name = 'x'", "name = 'y'"),
      code.replaceAll("'x'", "'y'"),
    );
  });

  test('finds text in spite of trailing spaces', () {
    expect(
      edit('a  \nb\t\nc\n', 'a\nb', 'A\nB'),
      allOf(startsWith('A'), contains('\nB'), endsWith('c\n')),
    );
  });

  test('finds text with another indentation and keeps that of the file', () {
    expect(
      edit(
        code,
        'if (name.isEmpty) {\n  print("hello");\n}',
        'if (name.isEmpty) {\n  print("bye");\n}',
      ),
      code.replaceAll('hello', 'bye'),
    );
  });

  test('finds text with typographic quotes and dashes', () {
    expect(edit('say “hi” – now\n', 'say "hi" - now', 'x'), 'x\n');
    expect(
      edit('say “hi” – now\n', 'say "hi" - now', 'say "hi" - later'),
      'say “hi” – later\n',
    );
  });

  test('finds text whose line breaks came as \\n', () {
    expect(edit('a\nb\nc\n', r'a\nb', 'z'), 'z\nc\n');
  });

  test('refuses an ambiguous text and says how often it is there', () {
    final result = edit('x = 1\nx = 1\n', 'x = 1', 'x = 2');
    expect(result, startsWith('NOT: '));
    expect(result, contains('2'));
    expect(
      edit('x = 1\nx = 1\n', 'x = 1', 'x = 2', replaceAll: true),
      'x = 2\nx = 2\n',
    );
  });

  test('notices that the change is there already', () {
    expect(edit('final b = 2;\n', 'final a = 1;', 'final b = 2;'), 'ALREADY');
  });

  test('shows what is similar when nothing matches', () {
    final result = edit(code, "final name = compute('x');", 'y');
    expect(result, startsWith('NOT: '));
    expect(result, contains('final name'));
  });

  test('refuses an empty old text and one that changes nothing', () {
    expect(edit('a', '', 'b'), startsWith('NOT: '));
    expect(edit('abc', 'b', 'b'), startsWith('NOT: '));
  });

  test('does not take text far away for a match', () {
    expect(
      edit('alpha\nbeta\ngamma\n', 'completely\ndifferent\nlines', 'x'),
      startsWith('NOT: '),
    );
  });

  group('another entry of a list', () {
    test('is not taken for the one that was named', () {
      const rows =
          '2026-03-08,12.40,EUR,food,Bar Pinto,lunch with Luis\n'
          '2026-03-10,35.00,EUR,transport,Renfe,ticket to Porto\n';
      expect(
        edit(
          rows,
          '2026-04-10,35.00,EUR,transport,Renfe,ticket to Porto\n',
          '',
        ),
        allOf(startsWith('NOT: '), contains('2|2026-03-10')),
      );
      for (final (there, named) in [
        ('Ana: +34 600 111 222', 'Ana: +34 600 111 999'),
        (
          '- Call Juan Garcia about the boiler',
          '- Call Juana Garcia about the boiler',
        ),
        (
          'Flight to Rome, boarding at gate B',
          'Flight to Rome, boarding at gate C',
        ),
        ('Do not take the blue pills', 'Do take the blue pills'),
      ]) {
        for (final change in ['', '$named\nand more']) {
          expect(
            edit('first\n$there\nlast\n', named, change),
            allOf(startsWith('NOT: '), contains('2|$there')),
          );
          expect(
            edit('first\n$there\nlast\n', '\n$named\n', change),
            startsWith('NOT: '),
          );
        }
      }
    });

    const list =
        '## To do\n'
        '- Buy bread and milk for the weekend\n'
        '- Call Juan Garcia about the boiler\n'
        '- Pay the rent of 850\n';

    test('is not taken with the right ones around it', () {
      expect(
        edit(
          list,
          '- Buy bread and milk for the weekend\n'
              '- Call Juana Garcia about the boiler\n'
              '- Pay the rent of 850',
          '- Buy bread and milk for the weekend\n- Pay the rent of 850',
        ),
        startsWith('NOT: '),
      );
      // A line that the model did not know of.
      expect(
        edit(
          'one\nkeep this\ntwo\nthree\n',
          'one\n\ntwo\nthree.',
          'one\ntwo\nthree.',
        ),
        startsWith('NOT: '),
      );
    });

    test('keeps its text where it only says where the change is', () {
      expect(
        edit(
          list,
          '- Buy bread & milk for the weekend\n'
              '- Call Juan Garcia about the boiler\n'
              '- Pay the rent of 850',
          '- Buy bread & milk for the weekend\n'
              '- Call Juan Garcia about the heating\n'
              '- Ask Ana\n'
              '- Pay the rent of 850',
        ),
        list.replaceFirst('boiler\n', 'heating\n- Ask Ana\n'),
      );
    });

    test('has other numbers', () {
      for (final (there, named) in [('850', '950'), ('٨٥٠', '٩٥٠')]) {
        expect(
          edit(
            list.replaceFirst('850', there),
            '- Call Juan Garcia about the boiler\n- Pay the rent of $named',
            '- Pay the rent of $named',
          ),
          startsWith('NOT: '),
        );
      }
    });
  });

  test('codes for letters are not written into a file', () {
    const note = 'Compra: pan, leche y jabón para mañana\n';
    expect(
      edit(
        note,
        r'Compra: pan, leche y jab\u00f3n para ma\u00f1ana',
        r'Compra: pan y caf\u00e9 \ud83c\udf75 para ma\u00f1ana',
      ),
      'Compra: pan y café 🍵 para mañana\n',
    );
    // A file that holds such codes keeps them.
    expect(
      edit(r'{"a": "jab\u00f3n"}', r'jab\u00f3n', r'caf\u00e9'),
      r'{"a": "caf\u00e9"}',
    );
    // Half a character, and codes that stand for no letter, stay as they are.
    expect(
      edit(note, r'ma\u00f1ana', r'ma\u00f1ana \ud83c \u0000 \\u00e9'),
      note.replaceFirst(
        '\n',
        r' \ud83c \u0000 \\u00e9'
            '\n',
      ),
    );
    // So it is in a block whose surroundings are not as written.
    expect(
      edit(
        'To buy\n$note',
        'To buy:\nCompra: pan, leche y jab\\u00f3n para mañana',
        'To buy:\nCompra: caf\\u00e9',
      ),
      'To buy\nCompra: café\n',
    );
  });

  test('the last line is found without a line break', () {
    expect(edit('a\nb', 'b\n', 'c\n'), 'a\nc');
    expect(edit('a\nb', 'b\n', 'c\nd\n'), 'a\nc\nd');
    expect(edit('a\nb', 'b\n', ''), 'a\n');
    expect(edit('a\r\n  b\r\n  c', 'b\nc\n', 'd\n'), 'a\r\n  d');
    // It counts when the text has to be the only one, and when all are meant.
    expect(edit('b\na\nb', 'b\n', 'c\n'), contains('occurs 2 times'));
    expect(edit('b\na\nb', 'b\n', 'c\n', replaceAll: true), 'c\na\nc');
    expect(edit('a\nthe new line', 'b\n', 'the new line\n'), 'ALREADY');
  });

  test('keeps Windows line ends and a byte order mark', () {
    final bytes = utf8.encode('\ufeffa\r\nb\r\nc\r\n');
    final file = TextFile.decode(bytes)!;
    final outcome = replaceText(file.text, 'b', 'B\nB2');
    final edited = file.apply((outcome as Replaced).edits);
    expect(edited.encode(), utf8.encode('\ufeffa\r\nB\r\nB2\r\nc\r\n'));
  });

  test('a file that is not UTF-8 is not text', () {
    expect(TextFile.decode([0xff, 0xfe, 0x00, 0x41]), isNull);
  });

  test('is quick on a large file without a match', () {
    final big = List.generate(
      20000,
      (i) => 'line $i with some words',
    ).join('\n');
    final watch = Stopwatch()..start();
    expect(
      edit(big, 'nothing like this\nanywhere here\nat all', 'x'),
      startsWith('NOT: '),
    );
    expect(watch.elapsedMilliseconds, lessThan(5000));
  });

  test('a diff has the changed lines with their context', () {
    final before = [for (var i = 1; i <= 20; i++) 'l$i'].join('\n');
    final diff = unifiedDiff(
      '$before\n',
      '${before.replaceFirst('l10', 'new')}\n',
      path: 'a.txt',
    );
    expect(diff, contains('-l10\n+new'));
    expect(diff, contains('@@ -7,7 +7,7 @@'));
    expect(diff, isNot(contains('l3\n')));
    expect(unifiedDiff('a\n', 'a\n', path: 'a'), '');
  });
}
