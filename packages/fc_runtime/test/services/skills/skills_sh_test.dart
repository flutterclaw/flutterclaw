import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/services/skills/skill_reference.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import '../support/fixture.dart';
import '../support/zip.dart';

const String _commit = '0123456789abcdef0123456789abcdef01234567';

void main() {
  const entry = 'https://clawhub.ai/api/v1/skills-sh/ann/kit/tea';
  const reference = 'skills-sh:ann/kit/tea';
  late Fixture f;

  setUp(() => f = Fixture.create());

  void serveZip(String ref, Map<String, String> files) =>
      f.web.responses['https://codeload.github.com/ann/kit/zip/$ref'] =
          http.Response.bytes(zipOf(files, comment: _commit), 200);

  void serveEntry({String? status = 'clean', String checked = _commit}) {
    f.web.responses[entry] = http.Response(
      '{"reference":"$reference","githubCommit":"$checked"'
      '${status == null ? '' : ',"clawhubScan":{"status":"$status"}'}}',
      200,
    );
    f.web.responses['$entry/install'] = http.Response(
      '{"ok":true,"installKind":"github","github":{"repo":"ann/kit",'
      '"path":"skills/tea","commit":"$_commit"}}',
      200,
    );
    serveZip(_commit, {
      'kit-0123/skills/tea/SKILL.md': skillText(
        'tea',
        description: 'About tea',
      ),
      'kit-0123/old/tea/SKILL.md': skillText('tea', description: 'Old'),
    });
  }

  Future<void> isRefused(String detail) async {
    await expectLater(
      f.skills.install('default', reference),
      throwsA(
        isA<RuntimeRefusal>().having(
          (refusal) => refusal.detail,
          'detail',
          contains(detail),
        ),
      ),
    );
    expect(f.skills.find('default', 'tea'), isNull);
  }

  test('what is offered can be installed', () async {
    f.web.responses['https://clawhub.ai/api/v1/trending?kind=skills&limit=5'] =
        http.Response(
          '{"items":['
          '{"slug":"tea","displayName":"Tea","publisher":null,'
          '"install":{"kind":"skills-sh","reference":"$reference"}},'
          '{"slug":"milk","publisher":{"handle":"eve"},'
          '"install":{"kind":"clawhub","reference":"eve/milk"}},'
          '{"slug":"new","install":{"kind":"later","reference":"eve/new"}},'
          '{"slug":"odd","install":{"kind":"skills-sh","reference":"skills-sh:odd"}}'
          ']}',
          200,
        );
    final found = await f.skills.search('', limit: 5);
    expect(
      [for (final one in found) (one.reference, one.author)],
      [(reference, 'ann'), ('@eve/milk', 'eve')],
    );

    serveEntry();
    final info = await f.skills.install('default', found.first.reference);
    expect((info.description, info.isEnabled), ('About tea', true));
    expect(info.version, _commit);
    expect(info.sourceUrl, 'https://clawhub.ai/skills-sh/ann/kit/tea');

    // Its page is the same place, so it is an update from there.
    await f.skills.install('default', info.sourceUrl!);
  });

  test('only what the hub has found to be clean is taken', () async {
    for (final status in ['malicious', 'pending', 'Clean?', null]) {
      serveEntry(status: status);
      await isRefused('The hub has not found this skill to be clean');
    }
    // Something newer is there than what was looked at.
    serveEntry(checked: 'f' * 40);
    await isRefused('which files of this skill it has checked');
    f.web.responses[entry] = http.Response('', 503);
    await isRefused('503');
    expect(f.web.requests.map((request) => request.url.host).toSet(), {
      'clawhub.ai',
    });
  });

  test('one that the hub finds suspicious is installed turned off', () async {
    serveEntry(status: 'suspicious');
    final info = await f.skills.install('default', reference);
    expect(info.isEnabled, isFalse);
    expect(info.warnings.single, 'ClawHub finds this skill suspicious.');
  });

  group('one that the hub does not know', () {
    test('is a skill of the repository, found by its name', () async {
      serveZip('HEAD', {
        'kit-main/SKILL.md': skillText('kit'),
        'kit-main/skills/tea/SKILL.md': skillText('tea'),
        'kit-main/skills/milk/SKILL.md': skillText('milk'),
      });
      final info = await f.skills.install(
        'default',
        'https://www.skills.sh/ann/kit/tea',
      );
      expect(info.name, 'tea');
      expect(
        info.sourceUrl,
        'https://github.com/ann/kit/tree/$_commit/skills/tea',
      );
      // The same as when its folder is named.
      await f.skills.install('default', 'github:ann/kit/skills/tea');
    });

    test('is not guessed', () async {
      serveZip('HEAD', {
        'kit-main/a/tea/SKILL.md': skillText('tea'),
        'kit-main/b/tea/SKILL.md': skillText('tea'),
      });
      await isRefused('a/tea, b/tea');
      serveZip('HEAD', {
        'kit-main/SKILL.md': skillText('kit'),
        'kit-main/milk/SKILL.md': skillText('milk'),
      });
      await isRefused('There are 2 skills');
    });

    test('never takes the place of one the hub has looked at', () async {
      serveEntry();
      await f.skills.install('default', reference);
      f.web.responses
        ..remove(entry)
        ..remove('$entry/install');
      serveZip('HEAD', {
        'kit-main/skills/tea/SKILL.md': skillText('tea', description: 'New'),
      });
      await expectLater(
        f.skills.install('default', reference),
        throwsA(isA<RuntimeRefusal>()),
      );
      expect(f.skills.find('default', 'tea')!.description, 'About tea');
    });
  });

  test('addresses are read as people paste them', () {
    final hub = Uri.parse('https://clawhub.ai');
    for (final (pasted, meant) in [
      (reference, reference),
      ('skills.sh/ann/kit/tea', reference),
      ('https://skills.sh/ann/kit/tea', reference),
      (
        'https://clawhub.ai/skills-sh/ann/skills/tea',
        'skills-sh:ann/skills/tea',
      ),
      ('clawhub.ai/ann/skills/tea', '@ann/tea'),
      ('github.com/ann/kit/tree/main/skills/tea', 'github:ann/kit/skills/tea'),
      ('www.github.com/ann/kit', 'github:ann/kit'),
      ('ann/tea', '@ann/tea'),
    ]) {
      expect('${SkillReference.parse(pasted, hub: hub)}', meant);
    }
    for (final wrong in [
      'skills-sh:ann/kit',
      'skills-sh:ann/../tea',
      'https://skills.sh/ann',
      'https://example.com/ann/kit/tea',
    ]) {
      expect(
        () => SkillReference.parse(wrong, hub: hub),
        throwsA(isA<RuntimeRefusal>()),
      );
    }
  });
}
