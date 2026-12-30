/// [text] with `�` for each half of a character that stands alone. A program that
/// cuts a text in the middle of an emoji leaves one.
///
/// Flutter draws no text with one in it, and some model providers refuse the whole
/// request. The length stays the same.
String withoutHalves(String text) => text.runes.any(_isHalf)
    ? String.fromCharCodes([
        for (final rune in text.runes) _isHalf(rune) ? 0xFFFD : rune,
      ])
    : text;

/// Two halves next to each other are read as one character, so what is left is
/// alone.
bool _isHalf(int rune) => rune >= 0xD800 && rune < 0xE000;
