import 'package:fc_phone/src/consent/visible_text.dart';
import 'package:test/test.dart';

void main() {
  test('what fits stays whole, without tricks', () {
    expect(visibleText(' ls -la\n', limit: 300), 'ls -la');
    expect(
      visibleText('rm \u202Etxt.exe${' ' * 300}; ls', limit: 300),
      'rm ⟨U+202E⟩txt.exe ⟨300 spaces⟩ ; ls',
    );
  });

  test('a long text keeps its beginning and its end, and says so', () {
    final text = 'begin ${'x' * 1000000} end';
    final shown = visibleText(text, limit: 300);
    expect(shown.length, lessThan(400));
    expect(shown, startsWith('begin xxx'));
    expect(shown, endsWith('xxx end'));
    expect(shown, contains('The middle of these 1,000,010 characters'));
  });

  test('a text that grows by being written out is limited too', () {
    final shown = visibleText('\u202E' * 1000, limit: 300);
    expect(shown.length, lessThan(400));
    expect(shown, contains('is not shown'));
  });

  test('no character is cut in two', () {
    for (var limit = 30; limit < 40; limit++) {
      for (final extra in ['', 'a', 'ab']) {
        final shown = visibleText('$extra${'😀' * 200}', limit: limit);
        expect(shown.runes.where((r) => r >= 0xD800 && r <= 0xDFFF), isEmpty);
        expect(shown, isNot(contains('U+D')));
      }
    }
  });
}
