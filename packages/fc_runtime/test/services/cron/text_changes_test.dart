import 'package:fc_runtime/src/services/cron/text_changes.dart';
import 'package:test/test.dart';

void main() {
  test('new and gone lines are told apart', () {
    expect(textChanges('a\nb\nb', 'b\nc\na'), 'New:\nc\nGone:\nb');
  });

  test('another order is no difference', () {
    expect(textChanges('a\nb', 'b\na'), isNull);
    expect(textChanges('', ''), isNull);
  });

  test('a filter looks at new lines only', () {
    expect(textChanges('Milk is out', '', filter: 'milk'), isNull);
    expect(textChanges('', 'MILK\nbread', filter: 'milk'), 'New:\nMILK');
  });

  test('space around lines says nothing', () {
    expect(readableLines('  a  \n\n\t\nb'), 'a\nb');
  });

  test('a long change is cut, and both parts are there', () {
    final changes = textChanges(
      [for (var i = 0; i < 3000; i++) 'old $i'].join('\n'),
      'x' * 20000,
    )!;
    expect(changes.length, lessThan(maxChangeLength + 200));
    expect(changes, contains('…'));
    expect(changes, contains('Gone:\nold 0'));
    expect(changes, contains('more lines)'));
  });
}
