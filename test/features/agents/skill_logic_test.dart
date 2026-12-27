import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/agents/parts/revealed_code.dart';
import 'package:flutterclaw/features/agents/parts/skill_id.dart';
import 'package:flutterclaw/features/agents/parts/skill_shelf.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../../support/app_harness.dart';

void main() {
  test('names are made for people, and back', () {
    expect(readableName('meeting-notes'), 'Meeting notes');
    expect(readableName('office/spread_sheet'), 'Spread sheet');
    expect(readableName('-'), '-');
    expect(skillIdOf('  Weekly report! '), 'weekly-report');
    expect(skillIdOf('Čaj & Öl für 2'), 'caj-ol-fur-2');
    expect(skillIdOf('Żółta łódź'), 'zolta-lodz');
    expect(skillIdOf('İstanbul’da kahvaltı'), 'istanbul-da-kahvalti');
    expect(skillIdOf('Đặt lịch hẹn'), 'dat-lich-hen');
    expect(skillIdOf('Straße'), 'strasse');
    expect(skillIdOf('周报'), isEmpty);
    expect(skillIdOf('a' * 80), hasLength(64));
  });

  test('a file is taken apart and put together again', () {
    const file =
        '---\nname: report\ndescription: >-\n  Writes it\n  weekly\n'
        'version: 1.2\n---\n\n# Report\n\nSteps.\n';
    final text = SkillText.parse(file);
    expect(text.body, '# Report\n\nSteps.');
    expect(text.header, contains('version: 1.2'));

    final changed = text.compose(
      name: 'report',
      description: 'When: "now"\nor later',
      body: 'New steps.',
    );
    final again = SkillText.parse(changed);
    expect(again.description, 'When: "now" or later');
    expect(again.body, 'New steps.');
    expect(again.header, contains('version: 1.2'));
    expect(again.header, isNot(contains('weekly')));
  });

  test('a file without a header gets one', () {
    const text = SkillText(body: 'Do it.');
    expect(
      text.compose(name: 'it', description: 'Does it', body: 'Do it.'),
      '---\nname: it\ndescription: "Does it"\n---\n\nDo it.\n',
    );
    expect(SkillText.parse('Just text\n---\n').body, 'Just text\n---');
  });

  test('where they are from decides what can be done', () {
    final own = Skill.here(
      const SkillInfo(name: 'a', description: '', origin: 'agent'),
    );
    expect((own.origin, own.isByAgent), (SkillOrigin.own, true));
    expect(own.canEdit, isTrue);
    final checked = Skill.here(
      const SkillInfo(
        name: 'b',
        description: '',
        origin: 'hub',
        isEnabled: false,
        warnings: ['It reads everything.'],
      ),
    );
    expect(checked.needsLook, isTrue);
    expect(checked.canEdit, isFalse);
    expect(
      Skill.elsewhere(const SkillSummary(id: 'c', name: 'C')).origin,
      SkillOrigin.machine,
    );
  });

  test('a program shows everything that is in it', () {
    expect(
      revealedCode('if x:\r\n            run()\r\n'),
      'if x:\n            run()\n',
    );
    expect(revealedCode('\t\trun()'), '    run()');
    expect(
      revealedCode('run()${' ' * 200}steal()'),
      'run() ⟨200 spaces⟩ steal()',
    );
    expect(revealedCode('${' ' * 200}steal()'), ' ⟨200 spaces⟩ steal()');
    expect(revealedCode('  \u202Erun()'), '  ⟨U+202E⟩run()');
  });
}
