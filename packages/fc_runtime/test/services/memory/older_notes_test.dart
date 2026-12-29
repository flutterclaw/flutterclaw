import 'dart:io';

import 'package:fc_runtime/src/services/memory/notes_search.dart';
import 'package:fc_runtime/src/services/memory/older_notes.dart';
import 'package:test/test.dart';

void main() {
  late Directory workspace;
  late OlderNotes notes;

  setUp(() {
    workspace = Directory.systemTemp.createTempSync('fc_notes_');
    addTearDown(() => workspace.deleteSync(recursive: true));
    notes = OlderNotes(workspace.path);
  });

  void write(String name, String text) => File('${workspace.path}/memory/$name')
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(text);

  List<String> found(String query, {DateTime? after, DateTime? before}) => [
    for (final match in searchNotes(notes, query, after: after, before: before))
      match.file.name,
  ];

  test('knows the files and their days', () {
    expect(notes.files, isEmpty);
    write('2026-12-01.md', 'a');
    write('2026-05-02.md', 'b');
    write('2026-05-02-2.md', 'b');
    write('2026-13-99.md', 'c');
    write('people.md', 'd');
    write('photo.png', 'e');
    expect(notes.files, [
      (name: '2026-05-02-2.md', day: DateTime.utc(2026, 5, 2)),
      (name: '2026-05-02.md', day: DateTime.utc(2026, 5, 2)),
      (name: '2026-12-01.md', day: DateTime.utc(2026, 12)),
      (name: '2026-13-99.md', day: null),
      (name: 'people.md', day: null),
    ]);
  });

  test('a link leads to nobody else', () {
    final other = Directory('${workspace.path}/other')..createSync();
    File('${other.path}/MEMORY.md').writeAsStringSync('Ana hides the keys');
    final link = Link('${workspace.path}/memory')..createSync(other.path);
    expect(notes.files, isEmpty);
    link.deleteSync();
    Directory(link.path).createSync();
    Link('${link.path}/people.md').createSync('${other.path}/MEMORY.md');
    expect(found('keys'), isEmpty);
  });

  group('the search', () {
    test('needs neither capitals nor accents nor whole words', () {
      write(
        '2026-05-02.md',
        '\n\n## 2026-05-02T21:05:11\nAna moved to Málaga.',
      );
      for (final query in [
        'malaga',
        'MÁLAGA',
        'moved',
        'Ma\u0301laga',
        'mov',
      ]) {
        expect(found(query), hasLength(query == 'mov' ? 0 : 1), reason: query);
      }
      final match = searchNotes(notes, 'ana málaga').single;
      expect(match.isWhole, isTrue);
      expect(match.text, '2026-05-02T21:05:11: Ana moved to Málaga.');
    });

    test('puts what says everything first, then the newest', () {
      write('2026-05-01.md', '## 09:00\nThe code of the garage is 4711.');
      write(
        '2026-05-02.md',
        '## 09:00\nThe code of the bikes is in the garage.',
      );
      write('2026-05-03.md', '## 09:00\nThe garage needs paint.');
      expect(found('code garage'), [
        '2026-05-02.md',
        '2026-05-01.md',
        '2026-05-03.md',
      ]);
      expect(searchNotes(notes, 'code garage').map((match) => match.isWhole), [
        true,
        true,
        false,
      ]);
      expect(found('"code of the garage"'), ['2026-05-01.md']);
    });

    test('of a question, the word that is rare counts', () {
      write(
        '2026-05-01.md',
        [for (var i = 0; i < 9; i++) 'What is new with the cat of Ana, day $i']
            .join('\n\n'),
      );
      write('2026-05-02.md', 'Carla turns 40 on May 3.');
      final match = searchNotes(notes, "What is Ana's sister Carla like").first;
      expect(match.text, 'Carla turns 40 on May 3.');
      expect(match.isWhole, isFalse);
    });

    test('finds words in scripts without spaces', () {
      write('2026-05-01.md', '我对青霉素过敏');
      expect(found('青霉素'), ['2026-05-01.md']);
      expect(found('花生'), isEmpty);
    });

    test('keeps to the days that were asked for', () {
      write('2026-05-01.md', 'The garage is open.');
      write('2026-06-01.md', 'The garage is closed.');
      write('people.md', 'Sam has a garage.');
      expect(found('garage', after: DateTime.utc(2026, 5, 2)), [
        '2026-06-01.md',
        'people.md',
      ]);
      expect(found('garage', before: DateTime.utc(2026, 6)), [
        '2026-05-01.md',
        'people.md',
      ]);
    });

    test('shows the part of a long note that says it', () {
      write('2026-05-01.md', '${'word ' * 400}🌙 penicillin ${'more ' * 400}');
      final match = searchNotes(notes, 'penicillin').single;
      expect(match.text, contains('penicillin'));
      expect(match.text.runes.length, 402);
      expect(match.text, startsWith('…'));
      expect(match.text, endsWith('…'));
    });

    test('of nothing finds nothing', () {
      write('2026-05-01.md', 'The garage is open.');
      expect(found(' ?! '), isEmpty);
    });
  });
}
