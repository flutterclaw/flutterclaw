/// Languages by their own names, which is how a person looks for theirs in any
/// app. They are names and are not translated.
const Map<String, String> _names = {
  'ar': 'العربية',
  'bn': 'বাংলা',
  'ca': 'Català',
  'cs': 'Čeština',
  'da': 'Dansk',
  'de': 'Deutsch',
  'el': 'Ελληνικά',
  'en': 'English',
  'es': 'Español',
  'fa': 'فارسی',
  'fi': 'Suomi',
  'fr': 'Français',
  'he': 'עברית',
  'hi': 'हिन्दी',
  'hu': 'Magyar',
  'id': 'Bahasa Indonesia',
  'it': 'Italiano',
  'ja': '日本語',
  'ko': '한국어',
  'ms': 'Bahasa Melayu',
  'nb': 'Norsk bokmål',
  'nl': 'Nederlands',
  'pl': 'Polski',
  'pt': 'Português',
  'ro': 'Română',
  'ru': 'Русский',
  'sk': 'Slovenčina',
  'sv': 'Svenska',
  'th': 'ไทย',
  'tr': 'Türkçe',
  'uk': 'Українська',
  'ur': 'اردو',
  'vi': 'Tiếng Việt',
  'zh': '中文',
};

/// "English (GB)" for `en-GB`, "Deutsch" for `de`. A language that is not known
/// is shown by its code.
String languageName(String tag) {
  final parts = tag.split(RegExp('[-_]'));
  final name = _names[parts.first.toLowerCase()];
  if (name == null) return tag;
  return parts.length == 1 ? name : '$name (${parts.last.toUpperCase()})';
}
