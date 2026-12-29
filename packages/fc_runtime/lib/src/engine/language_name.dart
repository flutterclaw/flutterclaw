/// The English name of the language [tag], such as `pt-BR`, for a model. One the
/// app is not translated into keeps its tag, which models know as well.
String languageName(String tag) {
  final parts = tag.split(RegExp('[-_]'));
  final name = _names[parts.first.toLowerCase()];
  if (name == null) return tag;
  return parts.length == 1 ? name : '$name (${parts.join('-')})';
}

const Map<String, String> _names = {
  'ar': 'Arabic',
  'cs': 'Czech',
  'de': 'German',
  'en': 'English',
  'es': 'Spanish',
  'fr': 'French',
  'hi': 'Hindi',
  'id': 'Indonesian',
  'it': 'Italian',
  'ja': 'Japanese',
  'ko': 'Korean',
  'nl': 'Dutch',
  'pl': 'Polish',
  'pt': 'Portuguese',
  'ru': 'Russian',
  'th': 'Thai',
  'tr': 'Turkish',
  'uk': 'Ukrainian',
  'vi': 'Vietnamese',
  'zh': 'Chinese',
};
