import 'package:flutter/widgets.dart';

/// [text] with its lines ending where a reader expects it.
///
/// Flutter breaks Korean between any two syllables, like Chinese, but Korean has
/// spaces and its readers expect whole words. And the last line of a Japanese or
/// Chinese text may be one character long, which looks like a mistake, as does a
/// line that begins with the dot between two facts.
///
/// Invisible joiners prevent that. They are only for the eye: what is read aloud,
/// copied or compared needs the text without them. Text that needs none is
/// returned as it is.
String withWholeWords(String text) => _joinedSyllables(
  text.contains(_dot) ? text.replaceAll(_dot, _dotAtEnd) : text,
);

/// Between two facts, as in "Telegram · 9:00".
const String _dot = ' · ';

/// It stays with the word before it.
const String _dotAtEnd = '\u00A0· ';

String _joinedSyllables(String text) {
  // Almost all text ends here, after one look at its characters.
  var first = 0;
  while (first < text.length && text.codeUnitAt(first) < _firstEastern) {
    first++;
  }
  if (first == text.length) return text;
  final last = _startOfLastWords(text);
  final joined = StringBuffer();
  for (var index = 0; index < text.length; index++) {
    final unit = text.codeUnitAt(index);
    joined.writeCharCode(unit);
    if (index + 1 == text.length) break;
    final next = text.codeUnitAt(index + 1);
    if (index >= last || _isOneWord(unit, next)) joined.write(_joiner);
  }
  return joined.length == text.length ? text : joined.toString();
}

const String _joiner = '\u2060';

/// A joiner gets the space between letters too, so all of them get a little less.
double? _spacingOf(String text, String shown, double? spacing) =>
    spacing == null ? null : spacing * text.length / shown.length;

/// Like [WholeWords], for a part of a text in the style [around].
TextSpan wholeWordsIn(TextStyle around, String text, {TextStyle? style}) {
  final shown = withWholeWords(text);
  if (identical(shown, text)) return TextSpan(text: text, style: style);
  return TextSpan(
    text: shown,
    semanticsLabel: text,
    style: (style ?? const TextStyle()).copyWith(
      letterSpacing: _spacingOf(
        text,
        shown,
        style?.letterSpacing ?? around.letterSpacing,
      ),
    ),
  );
}

/// How many characters are too few for a last line.
const int _fewest = 4;

/// Where the last [_fewest] characters of a Chinese or Japanese text begin.
int _startOfLastWords(String text) {
  final start = text.length - _fewest;
  // A short text would not have a first line to speak of.
  if (start < 2 * _fewest) return text.length;
  for (var index = start; index < text.length; index++) {
    if (!_isChineseOrJapanese(text.codeUnitAt(index))) return text.length;
  }
  return start;
}

/// Whether a Korean word goes on from one character to the next. A particle also
/// belongs to a name in other letters and to a closing quotation mark.
bool _isOneWord(int unit, int next) =>
    _isHangul(unit) && (_isHangul(next) || _isWord(next)) ||
    _isHangul(next) && (_isWord(unit) || _closing.contains(unit));

const int _firstEastern = 0x2E80;

bool _isHangul(int unit) => unit >= 0xAC00 && unit <= 0xD7A3;

bool _isWord(int unit) =>
    unit >= 0x30 && unit <= 0x39 ||
    unit >= 0x41 && unit <= 0x5A ||
    unit >= 0x61 && unit <= 0x7A ||
    unit >= 0xC0 && unit <= 0x24F;

const Set<int> _closing = {0x22, 0x27, 0x29, 0x5D, 0x25, 0x2019, 0x201D};

bool _isChineseOrJapanese(int unit) =>
    unit >= 0x3001 && unit <= 0x30FF ||
    unit >= 0x3400 && unit <= 0x9FFF ||
    unit >= 0xFF01 && unit <= 0xFF1F;

/// A [Text] with the lines of [withWholeWords]. Screen readers and what somebody
/// selects get [text] as it is.
class WholeWords extends StatelessWidget {
  const WholeWords(
    this.text, {
    this.style,
    this.maxLines,
    this.textAlign,
    this.textDirection,
    super.key,
  });

  final String text;
  final TextStyle? style;

  /// What does not fit into them ends with an ellipsis.
  final int? maxLines;

  final TextAlign? textAlign;
  final TextDirection? textDirection;

  @override
  Widget build(BuildContext context) {
    final shown = SelectionContainer.maybeOf(context) == null
        ? withWholeWords(text)
        : text;
    final overflow = maxLines == null ? null : TextOverflow.ellipsis;
    if (identical(shown, text)) {
      return Text(
        text,
        style: style,
        maxLines: maxLines,
        overflow: overflow,
        textAlign: textAlign,
        textDirection: textDirection,
      );
    }
    final whole = DefaultTextStyle.of(context).style.merge(style);
    // The words without joiners stay with the ones that are shown: screen readers
    // say them, and tests find them.
    return Text.rich(
      TextSpan(text: shown, semanticsLabel: text),
      style: whole.copyWith(
        letterSpacing: _spacingOf(text, shown, whole.letterSpacing),
      ),
      maxLines: maxLines,
      overflow: overflow,
      textAlign: textAlign,
      textDirection: textDirection,
    );
  }
}
