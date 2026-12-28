import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart' show DateFormat;

import 'generated/words.dart';
import 'generated/words_ar.dart';
import 'generated/words_cs.dart';
import 'generated/words_de.dart';
import 'generated/words_en.dart';
import 'generated/words_es.dart';
import 'generated/words_fr.dart';
import 'generated/words_hi.dart';
import 'generated/words_id.dart';
import 'generated/words_it.dart';
import 'generated/words_ja.dart';
import 'generated/words_ko.dart';
import 'generated/words_nl.dart';
import 'generated/words_pl.dart';
import 'generated/words_pt.dart';
import 'generated/words_ru.dart';
import 'generated/words_th.dart';
import 'generated/words_tr.dart';
import 'generated/words_uk.dart';
import 'generated/words_vi.dart';
import 'generated/words_zh.dart';

/// The languages of the app. There is one text for each language, but numbers,
/// money and dates are written as in the region of the phone: "2.31" in Mexico
/// and "2,31" in Spain.
abstract final class AppLanguages {
  /// English comes first: it is for phones in a language the app does not have.
  static final List<Locale> all = [
    const Locale('en'),
    for (final locale in Words.supportedLocales)
      if (locale.languageCode != 'en') locale,
  ];

  /// The regions `intl` can write dates and numbers for, where they differ from
  /// the usual form. Arabic is not among them: the digits would be others than
  /// those inside of the sentences.
  static const Map<String, Set<String>> regions = {
    'de': {'AT', 'CH'},
    'en': {'AU', 'CA', 'GB', 'IE', 'IN', 'NZ', 'SG', 'US', 'ZA'},
    'es': {'419', 'MX', 'US'},
    'fr': {'CA', 'CH'},
    'it': {'CH'},
    'pt': {'PT'},
    'zh': {'HK', 'TW'},
  };

  /// Regions that write numbers like Mexico and not like Spain.
  static const Set<String> _spanishWithPoint = {
    'CU', 'DO', 'GT', 'HN', 'NI', 'PA', 'PE', 'PR', 'SV', //
  };

  /// Regions with English that begin a date with the month.
  static const Set<String> _monthFirst = {
    'AS', 'GU', 'MP', 'PH', 'PR', 'UM', 'VI', //
  };

  /// What the app shows on a phone with the languages [ofPhone], the first one
  /// being the favorite. [chosen] is the language set in the app.
  ///
  /// The region is that of the phone, but only when the phone has it for the same
  /// language.
  static Locale shown(Locale? chosen, List<Locale>? ofPhone) {
    final language = basicLocaleListResolution(
      chosen == null ? ofPhone : [chosen],
      all,
    ).languageCode;
    final region = ofPhone
        ?.where((locale) => locale.languageCode == language)
        .firstOrNull
        ?.countryCode;
    return Locale(language, _known(language, region));
  }

  static String? _known(String language, String? region) {
    if (region == null || region.isEmpty) return null;
    if (regions[language]?.contains(region) ?? false) return region;
    return switch (language) {
      'es' when _spanishWithPoint.contains(region) => '419',
      // The day comes first in most of the world.
      'en' => _monthFirst.contains(region) ? 'US' : 'GB',
      _ => null,
    };
  }

  /// The words of [locale], which write numbers and dates as in its region.
  static Words words(Locale locale) {
    final name = locale.toString();
    // Numbers and sentences have the digits 0 to 9, and dates stand among them.
    DateFormat.useNativeDigitsByDefaultFor('ar', false);
    return switch (locale.languageCode) {
      'ar' => WordsAr(name),
      'cs' => WordsCs(name),
      'de' => WordsDe(name),
      'en' => WordsEn(name),
      'es' => WordsEs(name),
      'fr' => WordsFr(name),
      'hi' => WordsHi(name),
      'id' => WordsId(name),
      'it' => WordsIt(name),
      'ja' => WordsJa(name),
      'ko' => WordsKo(name),
      'nl' => WordsNl(name),
      'pl' => WordsPl(name),
      'pt' => WordsPt(name),
      'ru' => WordsRu(name),
      'th' => WordsTh(name),
      'tr' => WordsTr(name),
      'uk' => WordsUk(name),
      'vi' => WordsVi(name),
      'zh' => WordsZh(name),
      _ => lookupWords(locale),
    };
  }

  /// For the root of an app, in place of `Words.localizationsDelegates`.
  static const List<LocalizationsDelegate<Object?>> delegates = [
    _RegionalWords(),
    // Those of the packages are among them. The first one for a type counts.
    ...Words.localizationsDelegates,
  ];
}

class _RegionalWords extends LocalizationsDelegate<Words> {
  const _RegionalWords();

  @override
  Future<Words> load(Locale locale) =>
      SynchronousFuture(AppLanguages.words(locale));

  @override
  bool isSupported(Locale locale) => Words.delegate.isSupported(locale);

  @override
  bool shouldReload(_RegionalWords old) => false;
}
