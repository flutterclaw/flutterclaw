/// What the generator of Flutter cannot do with plural forms.
library;

/// The form of [text] for an exact number that is lost, because the plural
/// category for the same number is there too. They become the same argument, and
/// the first is lost with no more than a warning in every build.
///
/// A text for exactly 1 needs a key of its own, because "one" is also 21 in some
/// languages. "Zero" and "two" are nothing but 0 and 2 in the languages of the app.
String? lostForm(String text) {
  bool has(String form) => RegExp('$form\\s*\\{').hasMatch(text);
  for (final (number, category) in const ['zero', 'one', 'two'].indexed) {
    if (has('=$number') && has('\\b$category')) {
      return '"=$number" beside "$category"';
    }
  }
  return null;
}
