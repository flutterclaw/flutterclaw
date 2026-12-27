import 'package:fc_core/fc_core.dart' show LocalFormats;
import 'package:flutter/widgets.dart' show Locale;
import 'package:intl/date_symbol_data_custom.dart';
import 'package:intl/date_symbols.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;

/// Days, times and numbers as the app writes them, also for the isolate of the
/// agent: it carries the names and patterns of its language along, which only
/// the isolate of the screens has.
final class PhoneFormats implements LocalFormats {
  PhoneFormats._(
    this._locale,
    this._symbols,
    this._patterns, {
    required this._is24Hours,
  });

  /// For [locale], as `Words.localeName` has it.
  static Future<PhoneFormats> of(
    String locale, {
    required bool is24Hours,
  }) async {
    // Brings the names of days and months for every language.
    await GlobalMaterialLocalizations.delegate.load(_localeOf(locale));
    final format = DateFormat('', locale);
    return PhoneFormats._(format.locale, format.dateSymbols, {
      for (final skeleton in const ['E', 'yMMMEd', 'Hm', 'jm'])
        skeleton: DateFormat(skeleton, locale).pattern!,
    }, is24Hours: is24Hours);
  }

  final String _locale;
  final DateSymbols _symbols;
  final Map<String, String> _patterns;
  final bool _is24Hours;

  static Locale _localeOf(String name) {
    final [language, ...rest] = name.split('_');
    return Locale.fromSubtags(
      languageCode: language,
      scriptCode: rest.where((part) => part.length == 4).firstOrNull,
      countryCode: rest.where((part) => part.length != 4).firstOrNull,
    );
  }

  @override
  String day(DateTime wall) => _format('yMMMEd', wall);

  @override
  String time(DateTime wall) => _format(_is24Hours ? 'Hm' : 'jm', wall);

  // The fifth of January 2026 was a Monday.
  @override
  String weekday(int day) => _format('E', DateTime.utc(2026, 1, 4 + day));

  @override
  String number(num value) =>
      NumberFormat.decimalPattern(_locale).format(value);

  /// Whether this isolate can write dates in this language.
  bool get _isKnownHere {
    try {
      return DateFormat.localeExists(_locale);
    } on Exception {
      // Nobody has written any date here.
      return false;
    }
  }

  String _format(String skeleton, DateTime wall) {
    if (!_isKnownHere) {
      initializeDateFormattingCustom(
        locale: _locale,
        symbols: _symbols,
        patterns: _patterns,
      );
    }
    return DateFormat(_patterns[skeleton], _locale).format(wall);
  }
}
