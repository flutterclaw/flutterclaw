/// What the generator of Flutter cannot do with plural forms.
library;

/// Whether [text] has a form for exactly 1 and one for the plural category
/// "one". They become the same argument there, and the first is lost without a
/// word. A text for exactly 1 needs a key of its own, because "one" is also 21 in
/// some languages.
bool hasLostForm(String text) =>
    RegExp(r'=1\s*\{').hasMatch(text) && RegExp(r'\bone\s*\{').hasMatch(text);
