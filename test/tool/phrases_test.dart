import 'package:flutter_test/flutter_test.dart';

import '../../tool/phrases.dart';

void main() {
  group('the sentences of a file', () {
    (List<String>, List<String>) read(String source) {
      final problems = <String>[];
      return (phrasesIn(source, 'a.dart', problems).toList(), problems);
    }

    test('are found however they are written', () {
      final (sentences, problems) = read(r'''
        return say('Allowed: {action}', {'action': action});
        phrases.say(
          // Only here.
          "Don't allow",
        );
        say(
          'It is off. '
          'Turn it on.\n\u{201c}Yes\u201d',
        );
      ''');
      expect(sentences, [
        'Allowed: {action}',
        "Don't allow",
        'It is off. Turn it on.\n“Yes”',
      ]);
      expect(problems, isEmpty);
    });

    test('are not those of comments or of other names', () {
      final (sentences, problems) = read('''
        /// Such as `say('One')`.
        essay('Two');
      ''');
      expect([...sentences, ...problems], isEmpty);
    });

    test('have to stand there themselves', () {
      final (sentences, problems) = read(r'''
        say(text);
        say('Hello $name');
        say('Hello ' + name);
      ''');
      expect(sentences, isEmpty);
      expect(problems, [
        for (final line in [1, 2, 3])
          'a.dart:$line: say(…) needs the sentence itself',
      ]);
    });
  });

  test('notes stay with their sentences', () {
    expect(withNotes(['New', 'Fat'], {'Fat': 'In food', 'Gone': 'Something'}), {
      'New': '',
      'Fat': 'In food',
    });
  });

  test('a translation has every sentence with its placeholders', () {
    final gaps = <String>[];
    final problems = problemsOf(
      'de',
      {
        'Next: {time}': 'Am {time} geht es weiter',
        'Found: {count}': 'Gefunden: {anzahl}',
        'Paused': ' ',
        'Gone': 'Weg',
      },
      ['Next: {time}', 'Found: {count}', 'Paused', 'Finished'],
      gaps,
    ).toList();
    expect(problems, [
      contains('"Found: {count}" needs {count}'),
      contains('"Paused" is empty'),
      contains('no phrase "Gone"'),
    ]);
    expect(gaps.single, allOf(contains('1 phrases'), contains('"Finished"')));
  });

  test('the list for translators is up to date', () {
    final problems = <String>[];
    updatePhrases(isCheck: true, only: {'en'}, problems: problems, gaps: []);
    expect(problems, isEmpty);
  });
}
