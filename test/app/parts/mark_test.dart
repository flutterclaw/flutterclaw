import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/parts/mark.dart';

import '../../support/app_harness.dart';

void main() {
  /// The letter in the place of a sign, for a server that somebody named.
  Future<String> letterIn(WidgetTester tester, String? language) async {
    await TestApp().pump(
      tester,
      locale: language == null ? null : Locale(language),
      home: Mark.provider('ince', name: 'ince'),
    );
    final letter = find.descendant(
      of: find.byType(Mark),
      matching: find.byType(Text),
    );
    return tester.widget<Text>(letter).data!;
  }

  testWidgets('a name without a sign shows its first letter', (tester) async {
    expect(await letterIn(tester, null), 'I');
  });

  testWidgets('the letter is that of the language', (tester) async {
    expect(await letterIn(tester, 'tr'), 'İ');
  });
}
