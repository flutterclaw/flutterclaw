import 'dart:typed_data';

import 'package:fc_runtime/src/services/skills/skill_document.dart';
import 'package:fc_runtime/src/services/skills/skill_package.dart';
import 'package:test/test.dart';

import '../support/zip.dart';

Matcher _failsWith(String text) => throwsA(
  isA<SkillFormatException>().having(
    (e) => e.message,
    'message',
    contains(text),
  ),
);

void main() {
  test('takes the skill out of its top directory', () {
    final package = SkillPackage.fromZip(
      zipOf({
        'repo-main/README.md': 'no',
        'repo-main/skills/tea/SKILL.md': skillText('tea'),
        'repo-main/skills/tea/references/kinds.md': 'green',
        'repo-main/skills/tea/.git/config': 'x',
        'repo-main/skills/coffee/SKILL.md': skillText('coffee'),
      }),
      path: 'skills/tea',
    );
    expect(package.files.keys, ['SKILL.md', 'references/kinds.md']);
    expect(package.directoryName, 'tea');
    expect(package.skillText, contains('# tea'));
  });

  test('the hash does not depend on the order', () {
    final a = SkillPackage.fromZip(
      zipOf({'SKILL.md': skillText('a'), 'x.md': '1'}),
    );
    final b = SkillPackage.fromZip(
      zipOf({'x.md': '1', 'SKILL.md': skillText('a')}),
    );
    final c = SkillPackage.fromZip(
      zipOf({'x.md': '2', 'SKILL.md': skillText('a')}),
    );
    expect(a.hash, b.hash);
    expect(a.hash, isNot(c.hash));
  });

  test('asks which one when there are several', () {
    final zip = zipOf({
      'r/a/SKILL.md': skillText('a'),
      'r/b/SKILL.md': skillText('b'),
    });
    expect(() => SkillPackage.fromZip(zip), _failsWith('2 skills'));
    expect(() => SkillPackage.fromZip(zip, path: 'c'), _failsWith('no SKILL'));
  });

  group('refuses', () {
    final skill = {'SKILL.md': skillText('a')};

    for (final name in [
      '../evil.md',
      'a/../../evil.md',
      '/etc/passwd',
      r'a\..\evil.md',
      'a//b.md',
      'C:evil.md',
      'invoice\u202efdp.md',
    ]) {
      test('the name "$name"', () {
        expect(
          () => SkillPackage.fromZip(zipOf({...skill, name: 'x'})),
          throwsA(isA<SkillFormatException>()),
        );
      });
    }

    test('links', () {
      expect(
        () => SkillPackage.fromZip(
          zipOf(skill, links: {'notes.md': '/etc/passwd'}),
        ),
        _failsWith('link'),
      );
    });

    test('too many files', () {
      expect(
        () => SkillPackage.fromZip(
          zipOf({
            ...skill,
            for (var i = 0; i <= SkillPackage.maxFiles; i++) 'f$i.md': 'x',
          }),
        ),
        _failsWith('200 files'),
      );
    });

    test('a file or a total that is too large, however well it packs', () {
      expect(
        () => SkillPackage.fromZip(
          zipOf({...skill, 'big.txt': 'a' * (SkillPackage.maxFileBytes + 1)}),
        ),
        _failsWith('1 MB'),
      );
      expect(
        () => SkillPackage.fromZip(
          zipOf({
            ...skill,
            for (var i = 0; i < 6; i++)
              'f$i.txt': 'a' * SkillPackage.maxFileBytes,
          }),
        ),
        _failsWith('5 MB'),
      );
    });

    test('names that only differ in capitals', () {
      expect(
        () => SkillPackage.fromZip(zipOf({...skill, 'a.md': '1', 'A.md': '2'})),
        _failsWith('twice'),
      );
    });

    test('what is no archive or damaged', () {
      expect(
        () => SkillPackage.fromZip(Uint8List.fromList([1, 2, 3])),
        throwsA(isA<SkillFormatException>()),
      );
      final zip = zipOf(skill);
      expect(
        () => SkillPackage.fromZip(Uint8List.sublistView(zip, 0, 60)),
        throwsA(isA<SkillFormatException>()),
      );
    });
  });
}
