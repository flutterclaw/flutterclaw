import 'package:intl/intl.dart';

/// Writes times of day in the way of [locale], with 24 hours or with 12: that
/// is a switch of the phone, whatever is usual in the language.
DateFormat clockFormat(String locale, {required bool is24Hours}) {
  if (is24Hours) return DateFormat.Hm(locale);
  final usual = DateFormat.jm(locale);
  if (usual.pattern!.contains('a')) return usual;
  return DateFormat(switch (locale.split('_').first) {
    'ja' || 'zh' => 'ah:mm',
    'tr' => 'a h:mm',
    _ => 'h:mm a',
  }, locale);
}

/// Writes a day in numbers: "12/3/2025". Flutter brings no dates for these two
/// regions and would write them as in France and Italy.
DateFormat numericDate(String locale) => switch (locale) {
  'fr_CH' || 'it_CH' => DateFormat('dd.MM.y', locale),
  _ => DateFormat.yMd(locale),
};
