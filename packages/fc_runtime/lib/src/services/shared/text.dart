/// Number of characters as Hermes counts them: code points, not UTF-16 units.
int charCount(String text) => text.runes.length;

/// The first [max] code points of [text], with an ellipsis when something was
/// cut off. Never cuts through a surrogate pair.
String shorten(String text, int max) {
  if (text.length <= max || charCount(text) <= max) return text;
  return '${String.fromCharCodes(text.runes.take(max - 1)).trimRight()}…';
}

/// [text] on one line, for lists and previews.
String oneLine(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();

/// `1234567` as `1,234,567`, the way Hermes writes numbers for the model.
String grouped(int value) => value.toString().replaceAllMapped(
  RegExp(r'(\d)(?=(\d{3})+$)'),
  (match) => '${match[1]},',
);
