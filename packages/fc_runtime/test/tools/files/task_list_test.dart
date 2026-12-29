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
    ('a line', before.replaceFirst('- [ ] Water the plants\n', '')),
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

  test('not opening a task again', () {
    expect(isTickedOff('- [x] Pay', '- [ ] Pay'), isFalse);
  });
}
