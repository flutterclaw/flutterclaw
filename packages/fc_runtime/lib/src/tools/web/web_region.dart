/// The region of a BCP 47 [tag], such as `CN` of `zh-Hans-CN`. Null when it
/// names none.
String? regionOf(String? tag) {
  for (final part in (tag ?? '').split(RegExp('[-_]')).skip(1)) {
    // What follows a single letter is an extension, not the region.
    if (part.length == 1) return null;
    if (part.length == 2) return part.toUpperCase();
  }
  return null;
}

/// The language and the country for which pages and searches are asked, so that
/// somebody in Spain gets the dentists of Spain. Nothing finer is ever told.
final class WebRegion {
  const WebRegion._(this.language, this.country, this._isTraditional);

  /// From the tag that the system of the phone gives, never from the language of
  /// the app. What it does not name is not guessed: `es` alone is no country.
  factory WebRegion.of(String? tag) {
    final parts = (tag ?? '').split(RegExp('[-_]'));
    final language = parts.first.toLowerCase();
    if (!RegExp(r'^[a-z]{2,3}$').hasMatch(language) || language == 'und') {
      return unknown;
    }
    final country = regionOf(tag);
    return WebRegion._(
      language,
      country != null && RegExp(r'^[A-Z]{2}$').hasMatch(country)
          ? country
          : null,
      parts.contains('Hant') || const {'TW', 'HK', 'MO'}.contains(country),
    );
  }

  static const WebRegion unknown = WebRegion._(null, null, false);

  /// Two or three small letters. Null when nobody knows it.
  final String? language;

  /// Two capital letters, or null.
  final String? country;
  final bool _isTraditional;

  bool get isTraditionalChinese => language == 'zh' && _isTraditional;

  /// Such as `es-ES`, or only the language.
  String? get tag => language == null
      ? null
      : country == null
      ? language
      : '$language-$country';

  /// For the header `Accept-Language`. English is second, as sites without the
  /// language of the phone often have it.
  String get acceptLanguage => switch (this) {
    WebRegion(language: null) => 'en-US,en;q=0.8',
    WebRegion(language: 'en', country: null) => 'en',
    WebRegion(language: 'en') => '$tag,en;q=0.8',
    WebRegion(country: null) => '$language,en;q=0.5',
    _ => '$tag,$language;q=0.9,en;q=0.5',
  };
}
