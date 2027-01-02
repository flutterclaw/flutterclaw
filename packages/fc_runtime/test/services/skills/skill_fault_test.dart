import 'dart:io';

import 'package:fc_runtime/fc_runtime.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import '../support/fixture.dart';
import '../support/zip.dart';

void main() {
  const search = 'https://clawhub.ai/api/v1/search?q=tea&limit=5';
  const api = 'https://clawhub.ai/api/v1/skills/tea';
  late Fixture f;

  setUp(() => f = Fixture.create());

  Matcher fails(SkillFault fault, {Duration? wait}) => throwsA(
    isA<RuntimeRefusal>().having(SkillFault.of, 'fault', (
      fault: fault,
      wait: wait,
    )),
  );

  test('the hub asks to wait', () async {
    final later = f.clock.now().add(const Duration(minutes: 2));
    for (final (status, header, wait) in [
      (429, '34', const Duration(seconds: 34)),
      (503, '5', const Duration(seconds: 5)),
      (429, 'soon', null),
      (429, null, null),
    ]) {
      f.web.responses[search] = http.Response(
        '{"ok":false}',
        status,
        headers: {'retry-after': ?header},
      );
      await expectLater(
        f.skills.search('tea', limit: 5),
        fails(SkillFault.busy, wait: wait),
      );
    }
    f.web.responses[search] = http.Response(
      '',
      429,
      headers: {'retry-after': HttpDate.format(later)},
    );
    await expectLater(
      f.skills.search('tea', limit: 5),
      throwsA(
        isA<RuntimeRefusal>().having(
          (refusal) => SkillFault.of(refusal)!.wait!.inSeconds,
          'wait',
          inInclusiveRange(118, 120),
        ),
      ),
    );
  });

  test('the hub does not answer as it should', () async {
    for (final answer in [
      http.Response('', 503),
      http.Response('{"ok":false}', 500),
      http.Response('<html>', 200),
    ]) {
      f.web.responses[search] = answer;
      await expectLater(
        f.skills.search('tea', limit: 5),
        fails(SkillFault.unreachable),
      );
    }
  });

  test('a skill cannot be had', () async {
    Future<void> failsWith(SkillFault fault) =>
        expectLater(f.skills.install('default', '@ann/tea'), fails(fault));
    void install(int status, String body) =>
        f.web.responses['$api/install?ownerHandle=ann'] = http.Response(
          body,
          status,
        );
    void archive(Map<String, String> files) =>
        f.web.responses['https://clawhub.ai/dl/tea.zip'] = http.Response.bytes(
          zipOf(files),
          200,
        );

    await failsWith(SkillFault.missing);
    install(403, 'Blocked');
    await failsWith(SkillFault.withheld);
    install(403, '{"ok":false,"message":"It is being scanned."}');
    await failsWith(SkillFault.withheld);
    install(200, '{"ok":true,"archive":{"downloadUrl":"/dl/tea.zip"}}');
    archive({'README.md': 'no'});
    await failsWith(SkillFault.unusable);
    archive({'SKILL.md': skillText('tea'), 'big.md': 'x' * (1024 * 1024 + 1)});
    await failsWith(SkillFault.tooLarge);

    const verify = '$api/verify?ownerHandle=ann';
    archive({'SKILL.md': skillText('tea')});
    f.web.responses[verify] = http.Response(
      '{"decision":"fail","security":{"status":"malicious"}}',
      200,
    );
    await failsWith(SkillFault.harmful);
    f.web.responses[verify] = http.Response(
      '{"decision":"fail","security":{"status":"pending"}}',
      200,
    );
    await failsWith(SkillFault.withheld);

    f.web.responses.remove(verify);
    await f.skills.write('default', 'tea', skillText('tea'));
    await failsWith(SkillFault.nameTaken);
    await f.skills.remove('default', 'tea');
    final info = await f.skills.install('default', '@ann/tea');
    expect(info.reference, '@ann/tea');
  });
}
