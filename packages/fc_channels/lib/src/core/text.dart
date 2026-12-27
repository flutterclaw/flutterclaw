/// The first [length] characters of [text], with an ellipsis when something was
/// cut. Characters outside the basic plane stay whole.
String shorten(String text, int length) {
  if (text.length <= length) return text;
  final runes = text.runes;
  return runes.length <= length
      ? text
      : '${String.fromCharCodes(runes.take(length - 1)).trimRight()}…';
}

String oneLine(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();

/// Characters that hide text or change the order in which it is shown. The
/// joiners inside emoji and some scripts are not among them.
final RegExp hiddenCharacters = RegExp(
  '[\u0000\u200b\u200e\u200f\u202a-\u202e\u2060-\u2069\ufeff]|'
  '[\\u{E0000}-\\u{E007F}]',
  unicode: true,
);

/// A name or a text of a stranger as one line for a list.
String label(String text, int length) =>
    shorten(oneLine(text.replaceAll(hiddenCharacters, '')), length);
