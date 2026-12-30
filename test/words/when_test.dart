import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/words/words.dart';
import 'package:intl/date_symbol_data_local.dart';

void main() {
  setUpAll(initializeDateFormatting);

  final words = lookupWords(const Locale('en'));
  final now = DateTime(2026, 3, 18, 14, 30);
  final when = When(words, now, is24Hours: true);

  test('in a list', () {
    expect(when.inList(DateTime(2026, 3, 18, 14, 29, 30)), 'Now');
    expect(when.inList(DateTime(2026, 3, 18, 0, 5)), '00:05');
    expect(when.inList(DateTime(2026, 3, 17, 23, 59)), 'Yesterday');
    expect(when.inList(DateTime(2026, 3, 13, 9)), 'Fri');
    expect(when.inList(DateTime(2026, 3, 11, 9)), 'Mar 11');
    expect(when.inList(DateTime(2025, 12, 31)), '12/31/2025');
    // The clock of another machine may be ahead.
    expect(when.inList(DateTime(2026, 3, 18, 14, 31)), '14:31');
  });

  test('a day of another year as in the region', () {
    final day = DateTime(2025, 12, 3);
    String written(String language, String? region) => When(
      AppLanguages.words(Locale(language, region)),
      now,
      is24Hours: true,
    ).date(day);
    expect(written('fr', null), '03/12/2025');
    expect(written('fr', 'CH'), '03.12.2025');
    expect(written('it', 'CH'), '03.12.2025');
    expect(written('de', 'CH'), '3.12.2025');
    expect(written('en', 'GB'), '03/12/2025');
    expect(written('en', 'US'), '12/3/2025');
  });

  test('the digits are those of the numbers', () {
    for (final locale in Words.supportedLocales) {
      final words = AppLanguages.words(locale);
      final when = When(words, now, is24Hours: true);
      expect(when.time(now), contains(RegExp('[0-9]{2}')), reason: '$locale');
      expect(when.date(DateTime(2025, 12, 3)), contains('2025'));
      expect(words.number(12), '12', reason: '$locale');
    }
  });

  test('with the time', () {
    expect(when.full(DateTime(2026, 3, 18, 9)), 'Today, 09:00');
    expect(when.full(DateTime(2026, 3, 19, 9)), 'Tomorrow, 09:00');
    expect(when.full(DateTime(2026, 3, 17, 9)), 'Yesterday, 09:00');
    expect(when.full(DateTime(2026, 3, 23, 9)), 'Monday, 09:00');
    expect(when.full(DateTime(2026, 4, 2, 9)), 'Apr 2, 09:00');
    expect(
      When(
        words,
        now,
        is24Hours: false,
      ).full(DateTime(2026, 3, 18, 21)).replaceAll('\u202f', ' '),
      'Today, 9:00 PM',
    );
  });

  test('to come, in words that stay true', () {
    expect(when.lasting(DateTime(2026, 3, 18, 21)), '21:00');
    // Tomorrow is a word for one day only.
    expect(when.lasting(DateTime(2026, 3, 19, 9)), '09:00');
    expect(when.lasting(DateTime(2026, 3, 19, 21)), 'Thursday, 21:00');
    expect(when.lasting(DateTime(2026, 3, 24, 9)), 'Tuesday, 09:00');
    expect(when.lasting(DateTime(2026, 3, 25, 9)), 'Mar 25, 09:00');
  });

  test('inside a sentence', () {
    final said = when.within;
    expect(said.full(DateTime(2026, 3, 17, 9)), 'yesterday, 09:00');
    expect(said.day(DateTime(2026, 3, 18)), 'today');
    expect(said.day(DateTime(2026, 3, 20)), 'Friday');
  });

  test('a day that stands alone begins with a capital letter', () {
    final spanish = When(lookupWords(const Locale('es')), now, is24Hours: true);
    final monday = DateTime(2026, 3, 23, 9);
    expect(spanish.full(monday), 'Lunes, 9:00');
    expect(spanish.within.full(monday), 'lunes, 9:00');
  });

  test('periods', () {
    expect(
      when.span(DateTime(2026, 3, 18, 9), DateTime(2026, 3, 18, 10)),
      'Today, 09:00 – 10:00',
    );
    expect(
      when.span(DateTime(2026, 3, 18, 22), DateTime(2026, 3, 19, 1)),
      'Today, 22:00 – tomorrow, 01:00',
    );
    expect(when.span(DateTime(2026, 3, 19), DateTime(2026, 3, 20)), 'Tomorrow');
    expect(
      when.span(DateTime(2026, 3, 18), DateTime(2026, 3, 20, 23, 59, 59)),
      'Today – Friday',
    );
    expect(
      when.span(DateTime(2026, 4, 1), DateTime(2026, 5, 1)),
      'Apr 1 – Apr 30',
    );
    // The hour that is missing in spring in many countries.
    expect(when.span(DateTime(2026, 3, 29), DateTime(2026, 3, 30)), 'Mar 29');
  });

  test('durations', () {
    String said(int seconds) => words.duration(Duration(seconds: seconds));
    expect(said(0), '0 s');
    expect(said(18), '18 s');
    expect(said(125), '2 min 5 s');
    expect(said(180), '3 min');
    expect(said(725), '12 min');
    expect(said(4800), '1 h 20 min');
    expect(said(7200), '2 h');
    expect(said(3600 * 47), '47 h');
    expect(said(86400 * 3), '3 days');
  });
}
