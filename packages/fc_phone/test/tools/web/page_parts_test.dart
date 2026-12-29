import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/src/tools/web/page_key.dart';
import 'package:test/test.dart';

void main() {
  test('a web view says that it is the browser of the phone', () {
    expect(
      normalAgent(
        'Mozilla/5.0 (Linux; Android 15; Pixel 9 Build/AP4A; wv) '
        'AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 '
        'Chrome/146.0.7000.12 Mobile Safari/537.36',
      ),
      'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/146.0.0.0 Mobile Safari/537.36',
    );
    const iPhone =
        'Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) '
        'AppleWebKit/605.1.15 (KHTML, like Gecko) ';
    final safari = normalAgent('${iPhone}Mobile/15E148', version: '26.1');
    expect(safari, '${iPhone}Version/26.1 Mobile/15E148 Safari/604.1');
    expect(normalAgent(safari, version: '26.1'), safari);
    expect(
      normalAgent(
        'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
        'AppleWebKit/605.1.15 (KHTML, like Gecko)',
        version: '18.5',
      ),
      endsWith('(KHTML, like Gecko) Version/18.5 Safari/605.1.15'),
    );
    expect(
      agentOf(PageBrowser.safari, isDesktop: true, normal: safari),
      allOf(contains('Macintosh'), contains('Version/26.1 Safari')),
    );
  });

  test('reads keys as models write them', () {
    String shown(String text) => PageKey.parse(text).shown;
    expect(
      shown(
        'esc'
        'ape',
      ),
      'Escape',
    );
    expect(shown('down'), 'ArrowDown');
    expect(shown('Shift+Tab'), 'Shift + Tab');
    expect(shown('ctrl+a'), 'Ctrl + A');
    expect(shown('Ctrl++'), 'Ctrl + +');
    expect(shown('space'), 'Space');
    expect(shown('f5'), 'F5');
    for (final text in ['Enterr', 'Hyper+A', 'F13']) {
      expect(() => shown(text), throwsA(isA<PhoneToolError>()), reason: text);
    }
    expect(PageKey.parse('Shift+Tab').isMoving, isTrue);
    for (final text in ['Enter', 'Space', 'a', 'Ctrl+Home', 'Backspace']) {
      expect(PageKey.parse(text).isMoving, isFalse, reason: text);
    }
  });
}
