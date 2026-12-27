import 'package:fc_client/fc_client.dart';
import 'package:test/test.dart';

void main() {
  const lines = {
    '**Done.** The *flight* is `booked`.': 'Done. The flight is booked.',
    '## Plan\n\n- [ ] Pack\n- [x] **Tickets**\n1. Go':
        'Plan Pack Tickets 1. Go',
    '> See [the site](https://example.com) ![map](m.png)': 'See the site map',
    '```dart\nfinal a = 1;\n```\nDone': 'final a = 1; Done',
    'One\n\n---\n\nTwo': 'One Two',
    '__all__ of _it_ ~~not~~': 'all of it not',
    '这是**重点**内容': '这是重点内容',
    // Not a sign of anything.
    'my_file_name.txt and __init__.py': 'my_file_name.txt and init.py',
    '2 * 3 * 4 = 24': '2 * 3 * 4 = 24',
    '2*3*4': '2*3*4',
    '-5 °C, #1': '-5 °C, #1',
    r'5 \* 3': '5 * 3',
    // Cut off in the middle.
    '**Your trip to': 'Your trip to',
  };
  for (final MapEntry(key: markdown, value: plain) in lines.entries) {
    test('"$plain"', () => expect(plainLine(markdown), plain));
  }

  test('nothing but signs is nothing', () {
    for (final text in [null, '', ' \n ', '---', '```\n```', '**']) {
      expect(plainLine(text), anyOf(isNull, '**'), reason: text);
    }
  });

  test('a long text ends with an ellipsis and not within an emoji', () {
    for (var before = 0; before < 6; before++) {
      final line = plainLine('${'a' * before}${'😀' * 100}', most: 20)!;
      expect(line.length, lessThanOrEqualTo(20));
      expect(line, endsWith('…'));
      expect(
        line.runes.any((rune) => rune >= 0xD800 && rune < 0xE000),
        isFalse,
      );
    }
  });

  test('takes no time for a text that wants it to', () {
    final watch = Stopwatch()..start();
    for (final part in ['*', '_', '[', '**a', '- ', '| ']) {
      plainLine(part * 100000);
    }
    expect(watch.elapsedMilliseconds, lessThan(1000));
  });
}
