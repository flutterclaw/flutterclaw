import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/words/phone_formats.dart';
import 'package:flutterclaw/words/words.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

import '../support/app_harness.dart';

void main() {
  setUpAll(initializeDateFormatting);

  Words wordsOn(List<Locale> phone, {Locale? chosen}) =>
      AppLanguages.words(AppLanguages.shown(chosen, phone));

  test('every language has its own words', () {
    for (final locale in Words.supportedLocales) {
      final words = AppLanguages.words(locale);
      expect(words.runtimeType, lookupWords(locale).runtimeType);
      expect(words.localeName, '$locale');
    }
    expect(AppLanguages.all.toSet(), Words.supportedLocales.toSet());
  });

  test('nothing promises that this phone connects to WhatsApp', () {
    for (final locale in Words.supportedLocales) {
      final words = AppLanguages.words(locale);
      expect(words.phoneChannelsNone, isNot(contains('WhatsApp')));
    }
  });

  test('every region has numbers and dates of its own', () {
    for (final MapEntry(key: language, value: regions)
        in AppLanguages.regions.entries) {
      for (final region in regions) {
        final name = '${language}_$region';
        expect(DateFormat.localeExists(name), isTrue, reason: name);
        expect(NumberFormat.localeExists(name), isTrue, reason: name);
      }
    }
  });

  test('the region is that of the phone', () {
    String shown(List<Locale> phone, [Locale? chosen]) =>
        '${AppLanguages.shown(chosen, phone)}';
    const mexico = Locale('es', 'MX');
    expect(shown([mexico]), 'es_MX');
    expect(shown([const Locale('de', 'DE'), mexico]), 'de');
    // Chosen in the app, and one of those of the phone.
    expect(
      shown([const Locale('de', 'CH'), mexico], const Locale('es')),
      'es_MX',
    );
    // The phone says nothing about how English is written there.
    expect(shown([mexico], const Locale('en')), 'en');
    // Not known, but like others.
    expect(shown([const Locale('es', 'AR')]), 'es');
    expect(shown([const Locale('es', 'PE')]), 'es_419');
    expect(shown([const Locale('en', 'DE')]), 'en_GB');
    expect(shown([const Locale('en', 'PH')]), 'en_US');
    expect(shown([const Locale('ar', 'EG')]), 'ar');
    expect(
      shown([
        const Locale.fromSubtags(
          languageCode: 'zh',
          scriptCode: 'Hant',
          countryCode: 'TW',
        ),
      ]),
      'zh_TW',
    );
  });

  test('a phone in a language the app does not have shows English', () {
    expect(
      AppLanguages.shown(null, const [Locale('sv', 'SE')]).toString(),
      'en',
    );
    expect(AppLanguages.shown(null, null).toString(), 'en');
  });

  test('numbers, sizes and money', () {
    final mexico = wordsOn([const Locale('es', 'MX')]);
    final spain = wordsOn([const Locale('es', 'ES')]);
    expect(mexico.appRoutines, spain.appRoutines);
    expect(mexico.bytes(14700000), '14.7 MB');
    expect(spain.bytes(14700000), '14,7 MB');
    expect(mexico.dollars(2.31), contains('2.31'));
    expect(spain.dollars(2.31), contains('2,31'));
    // CLDR 48 separates thousands in Switzerland with the plain apostrophe.
    expect(wordsOn([const Locale('de', 'CH')]).number(12300.5), "12'300.5");
    expect(wordsOn([const Locale('it', 'CH')]).number(12300.5), "12'300.5");
    expect(wordsOn([const Locale('en', 'IN')]).number(1234567), '12,34,567');
  });

  test('the day comes first where people say it like that', () {
    final day = DateTime(2025, 12, 3);
    String date(Locale phone) => When(
      wordsOn([phone]),
      DateTime(2026, 3, 18),
      is24Hours: true,
    ).date(day);
    expect(date(const Locale('en', 'US')), '12/3/2025');
    expect(date(const Locale('en', 'GB')), '03/12/2025');
  });

  test('the clock is that of the phone, whatever the language', () async {
    final evening = DateTime(2026, 3, 18, 21, 5);
    for (final (language, twelve) in [
      ('de', '9:05 PM'),
      ('ja', '午後9:05'),
      ('zh', '下午9:05'),
      ('en', '9:05 PM'),
    ]) {
      final words = AppLanguages.words(Locale(language));
      for (final (is24Hours, said) in [(true, '21:05'), (false, twelve)]) {
        final when = When(words, evening, is24Hours: is24Hours);
        final time = when.time(evening).replaceAll('\u202f', ' ');
        expect(time, said, reason: language);
        final formats = await PhoneFormats.of(language, is24Hours: is24Hours);
        expect(formats.time(evening).replaceAll('\u202f', ' '), said);
      }
    }
  });

  testWidgets('the app follows the region of the phone', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('es', 'MX')];
    late String name;
    final page = Builder(
      builder: (context) {
        name = context.words.localeName;
        return const SizedBox();
      },
    );
    await TestApp().pump(tester, home: page);
    expect(name, 'es_MX');
    tester.platformDispatcher.localesTestValue = const [Locale('es', 'ES')];
    await tester.pumpAndSettle();
    expect(name, 'es');
    // Another language than that of the phone.
    tester.platformDispatcher.localesTestValue = const [
      Locale('de', 'DE'),
      Locale('es', 'MX'),
    ];
    await tester.pumpAndSettle();
    expect(name, 'de');
    await tester.pumpWidget(const SizedBox());
    await TestApp().pump(tester, home: page, locale: const Locale('es'));
    expect(name, 'es_MX');
  });
}
