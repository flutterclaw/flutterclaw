import 'dart:collection';

import '../text/local_formats.dart';
import '../text/phrases.dart';

/// Phrases that put every piece of a translated sentence between `⟦` and `⟧`.
///
/// Whatever a person reads then has its letters either in there or in a value.
/// [unmarked] finds the others.
Phrases markedPhrases({String language = 'en'}) => Phrases(
  language: language,
  translations: _Marks(),
  formats: const _MarkedFormats(),
);

/// The words of [text] that are neither translated nor one of [values], which
/// are what the test itself has put in.
///
/// It looks for Latin letters only, so values that a test chooses in Greek or
/// Cyrillic need not be named.
List<String> unmarked(String text, {Iterable<String> values = const []}) {
  // The longest first, because one can be a part of another.
  final given = [...values]..sort((a, b) => b.length.compareTo(a.length));
  var rest = text.replaceAll(RegExp('⟦[^⟦⟧]*⟧'), ' ');
  for (final value in given) {
    if (value.isNotEmpty) rest = rest.replaceAll(value, ' ');
  }
  return [for (final word in RegExp('[A-Za-z]+').allMatches(rest)) word[0]!];
}

final class _Marks extends MapBase<String, String> {
  static final RegExp _placeholder = RegExp(r'\{\w+\}');

  @override
  String operator [](Object? key) => '$key'.splitMapJoin(
    _placeholder,
    onNonMatch: (text) => text.isEmpty ? '' : '⟦$text⟧',
  );

  @override
  Iterable<String> get keys => const [];

  @override
  void operator []=(String key, String value) => throw UnsupportedError('Set');

  @override
  String? remove(Object? key) => throw UnsupportedError('Remove');

  @override
  void clear() => throw UnsupportedError('Clear');
}

final class _MarkedFormats implements LocalFormats {
  const _MarkedFormats();

  static const EnglishFormats _english = EnglishFormats();

  @override
  String day(DateTime wall) => '⟦${_english.day(wall)}⟧';

  @override
  String time(DateTime wall) => '⟦${_english.time(wall)}⟧';

  @override
  String weekday(int day) => '⟦${_english.weekday(day)}⟧';

  @override
  String number(num value) => _english.number(value);
}
