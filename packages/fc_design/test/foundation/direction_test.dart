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
}
