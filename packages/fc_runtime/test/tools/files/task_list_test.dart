import 'package:fc_runtime/src/tools/files/task_list.dart';
import 'package:test/test.dart';

/// What a routine may do with its list of tasks whatever it has read.
void main() {
  const before =
      '# Tasks\n'
      '\n'
      '- [ ] Water the plants\n'
      '  - [ ] and the roses\n'
      '1. [ ] Call Ana\n'
      '- Look at the [ ] in the form\n';

  for (final (what, after) in [
    ('nothing', before),
    ('a box', before.replaceFirst('- [ ] W', '- [x] W')),
    ('boxes further in', before.replaceAll(RegExp(r'\[ \] (?=and|C)'), '[X] ')),
    ('a line', before.replaceFirst('1. [ ] Call Ana\n', '')),
    ('a part of a task', before.replaceFirst('  - [ ] and the roses\n', '')),
    (
      'a task with its parts',
      before.replaceFirst(RegExp(r'- \[ \] Water.*\n.*roses\n'), ''),
    ),
    ('the end of lines', before.replaceAll('\n', ' \r\n').trimRight()),
    ('everything', ''),
    ('blank lines', before.replaceAll('\n', '\n\n')),
  ]) {
    test('taking away or ticking off $what', () {
      expect(isTickedOff(before, after), isTrue);
    });
  }

  for (final (what, after) in [
    ('a new line', '$before- [ ] Send the photos\n'),
    ('a new line that is done', '$before- [x] Send the photos\n'),
    ('other words', before.replaceFirst('Ana', 'Eve')),
    ('more words', before.replaceFirst('plants', 'plants, then pay Eve')),
    ('more words behind a tick', '- [x] Water the plants and pay Eve'),
    ('fewer words in a line', before.replaceFirst(' the plants', '')),
    ('another order', '1. [ ] Call Ana\n- [ ] Water the plants\n'),
    ('a line twice', '- [ ] Water the plants\n- [ ] Water the plants\n'),
    ('brackets that are no box', before.replaceFirst('the [ ]', 'the [x]')),
    ('other text in the box', before.replaceFirst('[ ] C', '[pay] C')),
    ('another depth', before.replaceFirst('  - [ ] and', '- [ ] and')),
    ('a line cut in two', before.replaceFirst('Call Ana', 'Call\nAna')),
  ]) {
    test('not $what', () => expect(isTickedOff(before, after), isFalse));
  }

  test('a list without signs in front', () {
    const list = 'Tasks:\nWater the plants\nCall Ana\n';
    expect(isTickedOff(list, 'Tasks:\nCall Ana'), isTrue);
    expect(isTickedOff(list, 'Tasks:'), isTrue);
    expect(isTickedOff(list, ''), isTrue);
  });

  group('what belongs together', () {
    const list =
        '# Every day\n'
        '- Answer the mails\n'
        '  but ask me before you send money\n'
        '  - and never on Sundays\n'
        '- [ ] Pay the rent\n'
        'but only from the old account\n'
        '\n'
        '## Not now\n'
        '- Pay Eve\n'
        '# Later\n'
        'When I travel:\n'
        '- Pay the hotel\n'
        '<!--\n'
        '- Pay Ben\n'
        '-->\n'
        '- Call Ana <!-- weekly -->\n';

    String without(List<String> lines) =>
        list.split('\n').where((line) => !lines.contains(line)).join('\n');

    for (final lines in const [
      ['- [ ] Pay the rent', 'but only from the old account'],
      [
        '- Answer the mails',
        '  but ask me before you send money',
        '  - and never on Sundays',
      ],
      ['## Not now', '- Pay Eve'],
      ['- Pay Eve'],
      ['- Pay the hotel'],
      ['- Pay Ben'],
      ['- Call Ana <!-- weekly -->'],
    ]) {
      test('goes together: ${lines.first}', () {
        expect(isTickedOff(list, without(lines)), isTrue);
      });
    }

    for (final lines in const [
      ['  but ask me before you send money'],
      ['  - and never on Sundays'],
      ['but only from the old account'],
      // They would belong to the line before.
      ['- Answer the mails'],
      ['- [ ] Pay the rent'],
      // Its tasks would not wait any more.
      ['# Every day'],
      ['## Not now'],
      ['When I travel:'],
      ['<!--'],
      ['-->'],
      ['<!--', '-->'],
    ]) {
      test('does not go alone: ${lines.join(' ')}', () {
        expect(isTickedOff(list, without(lines)), isFalse);
      });
    }

    test('stays with a fence around it', () {
      const example = 'Like this:\n```\n- Pay Ben\n```\n';
      expect(isTickedOff(example, 'Like this:\n- Pay Ben'), isFalse);
      expect(isTickedOff(example, 'Like this:\n```\n```'), isTrue);
    });
  });

  test('not opening a task again', () {
    expect(isTickedOff('- [x] Pay', '- [ ] Pay'), isFalse);
  });
}
