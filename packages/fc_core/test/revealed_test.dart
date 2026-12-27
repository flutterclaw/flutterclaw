import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

void main() {
  test('ordinary text stays as it is', () {
    for (final text in [
      'git push origin main',
      'Grüße, 你好, مرحبا, नमस्ते 👩‍👩‍👧 ❤️',
      'one\ntwo\n\nthree',
      // Persian and Hindi need joiners between letters.
      'می\u200cخواهم',
      'क्\u200dष',
    ]) {
      expect(revealed(text), text);
    }
  });

  test('what hides or reorders text is written out', () {
    expect(revealed('safe\u202Etxt.exe'), 'safe⟨U+202E⟩txt.exe');
    expect(revealed('rm\u200B -rf'), 'rm⟨U+200B⟩ -rf');
    // Between Latin letters a joiner has nothing to join.
    expect(revealed('a\u200Db'), 'a⟨U+200D⟩b');
    expect(revealed('echo ok\rrm -rf /'), 'echo ok␍rm -rf /');
    expect(revealed('a\x1B[2Kb'), 'a␛[2Kb');
    expect(revealed('one\r\ntwo'), 'one\ntwo');
  });

  test('gaps cannot push something out of sight', () {
    expect(revealed('ls${' ' * 400}; rm x'), 'ls ⟨400 spaces⟩ ; rm x');
    expect(revealed('ls${'\n' * 50}rm x'), 'ls\n⟨49 empty lines⟩\nrm x');
    final code = 'if x:\n${' ' * 12}y()';
    expect(revealed(code, keepsGaps: true), code);
  });
}
