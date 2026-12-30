import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

void main() {
  test('halves of characters are replaced, and whole ones stay', () {
    const whole = 'Olá 👩‍👩‍👧 𝒳 \uFFFD';
    expect(withoutHalves(whole), same(whole));
    expect(withoutHalves(''), '');
    expect(withoutHalves('a\uD83D'), 'a\uFFFD');
    expect(withoutHalves('\uDE00b'), '\uFFFDb');
    expect(withoutHalves('\uDE00\uD83D'), '\uFFFD\uFFFD');
    expect(withoutHalves('\uD83D\uD83D\uDE00'), '\uFFFD😀');
  });

  group('JSON', () {
    test('of other programs comes without halves', () {
      expect(
        decodeJson(r'{"a\ud83d":["x\uD83D",{"b":"\ud83d\ude00"}],"n":1.5}'),
        {
          'a\uFFFD': [
            'x\uFFFD',
            {'b': '😀'},
          ],
          'n': 1.5,
        },
      );
      expect(decodeJson(r'"C:\\ud83d"'), r'C:\ud83d');
      expect(tryDecodeJsonObject(r'{"a":"\ud83d"}'), {'a': '\uFFFD'});
      expect(() => decodeJson('{'), throwsFormatException);
    });

    test('for other programs is written without halves', () {
      expect(
        encodeJson({
          'a': ['x\uD83D', '😀', r'C:\ud83d', null, 2],
        }),
        r'{"a":["x�","😀","C:\\ud83d",null,2]}',
      );
    });
  });
}
