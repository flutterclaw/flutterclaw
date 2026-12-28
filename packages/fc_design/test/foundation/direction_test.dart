import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const ltr = TextDirection.ltr;
  const rtl = TextDirection.rtl;

  test('what somebody wrote goes by its first letter', () {
    expect(textDirectionOf('مساعد for work', ltr), rtl);
    expect(textDirectionOf('2. Molty مساعد', rtl), ltr);
    for (final around in TextDirection.values) {
      expect(textDirectionOf('12:30 …', around), around);
    }
  });

  test('a label keeps the order of the app as long as it can', () {
    // A name.
    expect(labelDirectionOf('مساعد البحث…', ltr), rtl);
    expect(labelDirectionOf('What now?', rtl), ltr);
    // A sentence of the app that begins with one.
    expect(labelDirectionOf('مساعد uses it', ltr), ltr);
    expect(labelDirectionOf('Molty يستخدمها', rtl), rtl);
    for (final around in TextDirection.values) {
      expect(labelDirectionOf('🦞 268', around), around);
    }
  });

  test('each line of a card has the order it was written in', () {
    // Lines of the app stay as they are, also with a name at the beginning.
    const ours = '“Dentist”\nالجمعة 20 مارس، 9:00\nMolty يضيفه';
    expect(
      inOwnOrder(ours, rtl),
      '\u2066“Dentist”\u2069\nالجمعة 20 مارس، 9:00\nMolty يضيفه',
    );
    expect(inOwnOrder('Hello.\n\n12:30', ltr), 'Hello.\n\n12:30');
  });

  test('facts next to each other keep their places', () {
    // Else the name and the time are one piece, and “ص” stands beside the name.
    expect(
      inOwnOrder('Telegram · 9:00 ص', rtl),
      '\u2066Telegram\u2069 · \u20679:00 ص\u2069',
    );
    expect(
      inOwnOrder('مساعد · 9:00 AM', ltr),
      '\u2067مساعد\u2069 · \u20669:00 AM\u2069',
    );
    // A sentence of the app among them that begins with a name.
    expect(
      inOwnOrder('Molty يعمل · أمس', rtl),
      '\u2067Molty يعمل\u2069 · \u2067أمس\u2069',
    );
    for (final (text, around) in [
      ('Telegram · 9:00 AM', ltr),
      ('أمس · 9:00 ص', rtl),
      ('Molty يضيفه', rtl),
      ('12 · 30', rtl),
    ]) {
      expect(inOwnOrder(text, around), text);
    }
  });
}
