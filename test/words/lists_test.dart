import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/words/words.dart';
import 'package:intl/date_symbol_data_local.dart';

void main() {
  setUpAll(initializeDateFormatting);

  final words = lookupWords(const Locale('en'));

  test('a list ends as in a sentence', () {
    expect(words.list([]), '');
    expect(words.list(['Mon']), 'Mon');
    expect(words.list(['Mon', 'Wed']), 'Mon and Wed');
    expect(words.list(['Mon', 'Wed', 'Thu', 'Fri']), 'Mon, Wed, Thu and Fri');
  });

  test('a row has only separators', () {
    expect(words.row([]), '');
    expect(words.row(['9120']), '9120');
    expect(words.row(['9120', '18789', '8642']), '9120, 18789, 8642');
  });

  test('Thai has a space around names, not around its own words', () {
    final words = lookupWords(const Locale('th'));
    expect(words.list(['ปฏิทิน', 'คำสั่ง']), 'ปฏิทินและคำสั่ง');
    expect(words.list(['ปฏิทิน', 'GitHub']), 'ปฏิทินและ GitHub');
    expect(words.list(['Telegram', 'Signal']), 'Telegram และ Signal');
  });

  test('a month above what happened in it begins with a capital letter', () {
    final then = DateTime(2025, 2);
    for (final (language, now, later) in [
      ('en', 'February', 'February 2025'),
      ('es', 'Febrero', 'Febrero de 2025'),
      ('pl', 'Luty', 'Luty 2025'),
      ('uk', 'Лютий', 'Лютий 2025\u202fр.'),
      ('ja', '2月', '2025年2月'),
      ('ko', '2월', '2025년 2월'),
    ]) {
      final words = lookupWords(Locale(language));
      expect(words.monthOf(then, isThisYear: true), now);
      expect(words.monthOf(then, isThisYear: false), later);
    }
    // Turkish has two letters i, and each has its own capital.
    expect(lookupWords(const Locale('tr')).begin('iki'), 'İki');
  });
}
