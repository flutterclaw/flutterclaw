import 'package:fc_runtime/src/services/cron/told_text.dart';
import 'package:test/test.dart';

void main() {
  test('a short text stays as it is', () {
    expect(startsOfLines('One\n\n  two', 20), 'One\n\n  two');
  });

  test('short lines leave their room to the long ones', () {
    final text = startsOfLines('News\n\n${'a' * 300}\n\n${'b' * 40}', 200);
    expect(text, startsWith('News\naaa'));
    expect(text, endsWith('…\n${'b' * 40}'));
    expect(text.length, inInclusiveRange(190, 200));
  });

  test('the headings stay when not every line has room', () {
    final text = startsOfLines(
      [for (var i = 0; i < 6; i++) '- Flat $i\n  ${'Two rooms. ' * 9}\n  Rent']
          .join('\n'),
      300,
    );
    expect(text, [for (var i = 0; i < 6; i++) '- Flat $i'].join('\n'));
  });

  test('a list that is too long says so', () {
    final text = startsOfLines(
      [for (var i = 0; i < 90; i++) '- Flat $i ${'x' * 50}'].join('\n'),
      400,
    );
    expect(text, contains('Flat 9 '));
    expect(text, endsWith('… (80 more)'));
    expect(text.length, lessThanOrEqualTo(400));
  });
}
