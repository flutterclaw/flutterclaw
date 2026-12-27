import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/talk/spoken.dart';

final _words = SpokenWords(
  code: 'some code',
  table: (rows) => 'a table with $rows rows',
);

List<String> _all(String markdown) => Spoken.all(markdown, _words);

/// The same, letter by letter, as a model writes it.
List<String> _slowly(String markdown) {
  final spoken = Spoken(_words);
  return [
    for (final letter in markdown.split('')) ...spoken.add(letter),
    ...spoken.finish(),
  ];
}

void main() {
  final cases = <String, (String, List<String>)>{
    'sentences': (
      'It is warm. Take a hat! Do you need one? Yes',
      ['It is warm.', 'Take a hat!', 'Do you need one?', 'Yes'],
    ),
    'markers': (
      'This is **very** _important_, see `main.dart` and ~~not~~ *that*.',
      ['This is very important, see main.dart and not that.'],
    ),
    'names with underscores stay': (
      'Open my_file_name now.',
      ['Open my_file_name now.'],
    ),
    'links and addresses': (
      'Read [the guide. Really](https://a.com/b.c?d=1) or '
          'https://www.example.com/x/y?z. Bye.',
      ['Read the guide. Really or example.com', 'Bye.'],
    ),
    'code': (
      'Try this:\n\n```dart\nprint("Hi. You.");\n```\n\nDone.',
      ['Try this:', 'some code', 'Done.'],
    ),
    'a table': (
      'Prices:\n\n| A | B |\n|---|---|\n| 1 | 2 |\n| 3 | 4 |\n\nCheap.',
      ['Prices:', 'a table with 2 rows', 'Cheap.'],
    ),
    'a table without outer bars': (
      'A | B\n--- | ---\n1 | 2\n\nCheap.',
      ['a table with 1 rows', 'Cheap.'],
    ),
    'a list': (
      'Today:\n- Milk\n- **Bread**, dark\n- [x] Eggs\n1. First\n2) Second',
      ['Today:', 'Milk', 'Bread, dark', 'Eggs', '1: First', '2: Second'],
    ),
    'headings and rules': (
      '# Plan. Now #\nFirst this.\n\n---\n\n> Quoted text.',
      ['Plan. Now', 'First this.', 'Quoted text.'],
    ),
    'abbreviations and numbers': (
      'Ask Dr. Weber on 3. March, e.g. at 9.30 a.m. or later. Good.',
      ['Ask Dr. Weber on 3. March, e.g. at 9.30 a.m. or later.', 'Good.'],
    ),
    'lines of one paragraph': (
      'This line\ngoes on here. And\nhere.',
      ['This line goes on here.', 'And here.'],
    ),
    'pictures in the text': ('Done 🎉 ✅. 👍', ['Done.']),
    'other scripts': ('今日は晴れです。傘は要りません。', ['今日は晴れです。', '傘は要りません。']),
    'code that was cut off': ('Look:\n```\nabc', ['Look:', 'some code']),
    'nothing to say': ('\n\n---\n\n***\n', []),
  };

  for (final MapEntry(key: name, value: (text, parts)) in cases.entries) {
    test('$name, at once', () => expect(_all(text), parts));
    test('$name, letter by letter', () => expect(_slowly(text), parts));
  }

  test('a sentence is given out as soon as the next one begins', () {
    final spoken = Spoken(_words);
    expect(spoken.add('It is warm.'), isEmpty);
    expect(spoken.add(' '), isEmpty);
    expect(spoken.add('T'), ['It is warm.']);
    expect(spoken.add('ake a hat. A'), ['Take a hat.']);
    expect(spoken.finish(), ['A']);
  });

  test('a sentence without an end is cut where one can breathe', () {
    final long = List.filled(30, 'one more of these, ').join();
    final parts = _all(long);
    expect(parts.length, greaterThan(1));
    expect(parts.every((part) => part.length <= 280), isTrue);
    expect(parts.join(' '), long.trim());
    expect(parts.first, endsWith(','));
  });

  test('a long text takes no noticeable time', () {
    final text = List.filled(2000, 'This is one of many sentences.').join(' ');
    final watch = Stopwatch()..start();
    expect(_slowly(text), hasLength(2000));
    expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
  });
}
