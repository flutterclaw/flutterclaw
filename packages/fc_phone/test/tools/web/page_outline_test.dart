import 'package:fc_phone/src/tools/web/page_outline.dart';
import 'package:test/test.dart';

String? _changes(String before, String after) =>
    PageOutline(after).changesSince(PageOutline(before));

void main() {
  final long = [for (var i = 0; i < 40; i++) 'line $i of the page'].join('\n');

  test('shows a long page in parts that join without a gap', () {
    final lines = [for (var i = 0; i < 2000; i++) 'text number $i'];
    final outline = PageOutline(lines.join('\n'));
    final seen = <String>[];
    var offset = 0;
    while (true) {
      final part = outline.part(offset: offset).split('\n');
      final hint = RegExp(
        r'^… (\d+) more lines: browser_snapshot with offset (\d+)$',
      ).firstMatch(part.last);
      if (hint == null) {
        seen.addAll(part);
        break;
      }
      seen.addAll(part.take(part.length - 1));
      offset = int.parse(hint[2]!);
      expect(seen.length, offset);
      expect(int.parse(hint[1]!), lines.length - offset);
    }
    expect(seen, lines);
  });

  test('shows one line that is longer than a part', () {
    final outline = PageOutline('${'x' * 30000}\nend');
    expect(outline.part(), contains('1 more lines'));
    expect(outline.part(offset: 1), 'end');
    expect(outline.part(offset: 2), '(There are only 2 lines.)');
  });

  test('says when the page goes on or is empty', () {
    expect(
      PageOutline('a', goesOn: true).part(more: 'ref e5 and '),
      'a\n… More lines: browser_snapshot with ref e5 and offset 1',
    );
    expect(PageOutline('').part(), '(The page shows nothing.)');
  });

  test('tells what was added, with the line it stands in', () {
    expect(
      _changes('$long\nlist\n a\n b', '$long\nlist\n a\n b\n c'),
      '  list\n+  c',
    );
  });

  test('tells what is gone, but not what only looks different', () {
    expect(
      _changes(
        '$long\n[e1] button "Menu" [collapsed]\n[e2] link "Old"\nend',
        '$long\n[e1] button "Menu" [expanded]\nend',
      ),
      '- [e2] link "Old"\n+ [e1] button "Menu" [expanded]',
    );
  });

  test('knows when nothing changed and when all did', () {
    expect(_changes(long, long), '');
    expect(_changes(long, 'something else'), isNull);
    expect(_changes('', long), isNull);
  });

  test('gives up on a comparison that would take too long', () {
    String page(String word) =>
        [for (var i = 0; i < 3000; i++) '$word $i'].join('\n');
    final watch = Stopwatch()..start();
    expect(_changes(page('a'), page('b')), isNull);
    expect(watch.elapsedMilliseconds, lessThan(500));
  });
}
