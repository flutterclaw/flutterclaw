/// [text] with `�` for each half of a character that stands alone, as a program
/// leaves one that cuts a text in the middle of an emoji. The engine throws when it
/// gets such a half, and then nothing of the page is drawn. The length stays the
/// same.
String drawable(String text) => text.runes.any(_isHalf)
    ? String.fromCharCodes([
        for (final rune in text.runes) _isHalf(rune) ? 0xFFFD : rune,
      ])
    : text;

bool _isHalf(int rune) => rune >= 0xD800 && rune < 0xE000;
