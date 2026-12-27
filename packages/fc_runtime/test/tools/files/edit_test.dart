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
