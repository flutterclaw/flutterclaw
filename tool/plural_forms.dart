/// What the generator of Flutter cannot do with plural forms.
library;

/// The form of [text] for an exact number that is lost, because the plural
/// category for the same number is there too. They become the same argument, and
/// the first is lost with no more than a warning in every build.
///
/// A text for exactly 1 needs a key of its own, because "one" is also 21 in some
/// languages. "Zero" is nothing but 0.
String? lostForm(String text) {
  bool has(String form) => RegExp('$form\\s*\\{').hasMatch(text);
  if (has('=1') && has(r'\bone')) return '"=1" beside "one"';
  if (has('=0') && has(r'\bzero')) return '"=0" beside "zero"';
  return null;
}
