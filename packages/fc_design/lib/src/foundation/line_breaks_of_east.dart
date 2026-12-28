import 'dart:math' as math;
import 'dart:typed_data';

/// No line ends here. It belongs to the character before it, so nothing else about
/// the text changes: with a character of its own, such as U+2060, Flutter cuts off
/// the end of a line whose letters stand close to each other.
const String lineJoiner = '\u200D';

/// A line may end here, and nothing is seen of it.
const String lineEnd = '\u200B';

bool isDigit(int unit) => unit >= 0x30 && unit <= 0x39;

/// Words of the app that the dictionary for line breaks does not know. It knows
/// words of Thai, which stand without spaces, and takes these apart.
///
/// Each becomes one piece, and a line may end before and after it.
String withWholeThai(String text) => text.replaceAllMapped(_thaiWords, (match) {
  final word = match[0]!;
  final whole = StringBuffer();
  for (var index = 0; index < word.length; index++) {
    if (index > 0 && _beginsThaiSyllable(word, index)) whole.write(lineJoiner);
    whole.writeCharCode(word.codeUnitAt(index));
  }
  final before = match.start > 0 && _isThai(text.codeUnitAt(match.start - 1));
  final after = match.end < text.length && _isThai(text.codeUnitAt(match.end));
  return '${before ? lineEnd : ''}$whole${after ? lineEnd : ''}';
});

final RegExp _thaiWords = RegExp(
  'เอเจนต์|แชท|แชต|บอท|แซนด์บ็อกซ์|โทเค็น|เทอร์มินัล|พร็อกซี|อีโมจิ|คอมเมนต์|'
  'แพ็กเกจ|แคตตาล็อก|ลิสต์|คลาวด์|รีสตาร์ท',
);

/// A consonant, or a vowel that is written before one. Never what stands above,
/// below or behind another letter: that would come apart on the screen.
bool _beginsThaiSyllable(String word, int at) {
  bool isLeading(int unit) => unit >= 0x0E40 && unit <= 0x0E44;
  final unit = word.codeUnitAt(at);
  return !isLeading(word.codeUnitAt(at - 1)) &&
      (isLeading(unit) || unit >= 0x0E01 && unit <= 0x0E2E);
}

bool _isThai(int unit) => unit >= 0x0E01 && unit <= 0x0E4E && unit != 0x0E46;

/// Chinese, Japanese and Korean. [room] is how many of their characters a line
/// has.
///
/// Korean has spaces, and its lines end there. In Japanese no line ends inside of
/// a word in katakana, of a short one in kanji or of an ending such as ください. Its
/// titles and buttons end where a phrase ends, so that what comes after a word stays with it, as a typesetter
/// does; in a longer text that would leave the lines uneven. And no text of these
/// languages has a last line of one or two characters, which looks like a mistake.
String withWholeEastern(String text, double room) {
  final length = text.length;
  final kinds = Uint8List(length + 1);
  var hasKana = false;
  for (var index = 0; index < length; index++) {
    final kind = kinds[index] = _kindOf(text.codeUnitAt(index));
    if (kind == _hiragana || kind == _katakana) hasKana = true;
  }
  final joins = Uint8List(length);
  final inPhrases = hasKana && length <= _fewForText;
  final last = _startOfLastWords(text);
  final ending = _startOfEnding(text, kinds, last);
  for (var index = 0; index + 1 < length; index++) {
    final join = index >= ending
        ? _word
        : _joinOf(text, kinds, index, hasKana: hasKana, inPhrases: inPhrases);
    joins[index] = index >= last && join != _word ? _lastWords : join;
  }
  if (hasKana) {
    for (final word in _kanaWords.allMatches(text)) {
      joins.fillRange(word.start, word.end - 1, _word);
    }
  }
  _shorten(joins, kinds, _phrase, math.max(_fewest.toDouble(), room * 0.6));
  _shorten(joins, kinds, _lastWords, room);
  _shorten(joins, kinds, _word, room);
  final shown = StringBuffer();
  for (var index = 0; index < length; index++) {
    shown.writeCharCode(text.codeUnitAt(index));
    if (joins[index] != 0) shown.write(lineJoiner);
  }
  return shown.toString();
}

/// More characters than that are a text, not a title.
const int _fewForText = 30;

const int _phrase = 1;
const int _lastWords = 2;
const int _word = 3;

/// Endings and small words of Japanese that are in most texts of the app. Nothing
/// but knowing them tells where they begin.
final RegExp _kanaWords = RegExp(
  'ください|ありません|あります|ませんでした|ません|ました|ます|でした|です|だけ|もう|'
  'から|まで|ため|または|あなた|しばらく|すべて|ここ|この|その|それ|する|した|して|こと|もの',
);

const int _han = 1;
const int _hiragana = 2;
const int _katakana = 3;
const int _hangul = 4;
const int _letter = 5;
const int _closing = 6;
const int _digit = 7;

int _kindOf(int unit) {
  if (unit < 0x2E80) {
    if (isDigit(unit)) return _digit;
    if (unit >= 0x41 && unit <= 0x5A ||
        unit >= 0x61 && unit <= 0x7A ||
        unit >= 0xC0 && unit <= 0x24F) {
      return _letter;
    }
    return _closers.contains(unit) ? _closing : 0;
  }
  if (isHan(unit) || unit == 0x3005) return _han;
  if (unit >= 0x3041 && unit <= 0x309F) return _hiragana;
  if (unit >= 0x30A1 && unit <= 0x30FF && unit != 0x30FB) return _katakana;
  if (unit >= 0xAC00 && unit <= 0xD7A3) return _hangul;
  return _closersOfEast.contains(unit) ? _closing : 0;
}

bool isHan(int unit) => unit >= 0x3400 && unit <= 0x9FFF;

const Set<int> _closers = {0x22, 0x27, 0x29, 0x5D, 0x25, 0x2019, 0x201D};

/// 」』）】
const Set<int> _closersOfEast = {0x300D, 0x300F, 0xFF09, 0x3011};

int _joinOf(
  String text,
  Uint8List kinds,
  int index, {
  required bool hasKana,
  required bool inPhrases,
}) {
  final kind = kinds[index];
  final next = kinds[index + 1];
  // A particle also belongs to a name in other letters and to a quotation mark.
  if (kind == _hangul) {
    return next == _hangul || next == _letter || next == _digit ? _word : 0;
  }
  if (next == _hangul) return kind >= _letter ? _word : 0;
  // "4月13日", "3件", "午後9:05"
  if (kind == _digit && next == _han) return _word;
  if (next == _digit) {
    return _beforeNumbers.contains(text.codeUnitAt(index)) ? _word : 0;
  }
  if (!hasKana) return 0;
  if (kind == _katakana && next == _katakana) return _word;
  if (kind == _han && next == _han) {
    return _isInShortWord(kinds, index) ? _word : 0;
  }
  if (!inPhrases) return 0;
  // Endings and particles, but not the お of "もう一度お試しください".
  if (next == _hiragana) {
    final isPolite =
        _polite.contains(text.codeUnitAt(index + 1)) &&
        kinds[index + 2] == _han &&
        (kind != _hiragana || _particles.contains(text.codeUnitAt(index)));
    return kind == 0 || isPolite ? 0 : _phrase;
  }
  // お or ご before a word.
  return kind == _hiragana &&
          next == _han &&
          _polite.contains(text.codeUnitAt(index))
      ? _phrase
      : 0;
}

/// 月, 第, 前, 後, 午
const Set<int> _beforeNumbers = {0x6708, 0x7B2C, 0x524D, 0x5F8C, 0x5348};
const Set<int> _polite = {0x304A, 0x3054};

/// を, に, は, が, で, と, の, へ, も
const Set<int> _particles = {
  0x3092, 0x306B, 0x306F, 0x304C, 0x3067, 0x3068, 0x306E, 0x3078, 0x3082, //
};

/// Whether no line ends after [index] in a row of kanji: words have two or three,
/// and four are mostly two words. In a longer row nobody can tell without knowing
/// the words.
bool _isInShortWord(Uint8List kinds, int index) {
  var start = index;
  while (start > 0 && kinds[start - 1] == _han) {
    start--;
  }
  var end = index + 2;
  while (kinds[end] == _han) {
    end++;
  }
  return switch (end - start) {
    2 || 3 => true,
    4 => (index - start).isEven,
    _ => false,
  };
}

/// Lets go of the joins of one [kind] where a piece is wider than [most] characters: it
/// would leave the line before it empty, or be torn at any place.
void _shorten(Uint8List joins, Uint8List kinds, int kind, double most) {
  var start = 0;
  var width = 0.0;
  for (var index = 0; index < joins.length; index++) {
    width += kinds[index] == _letter || kinds[index] == _digit ? 0.55 : 1;
    if (joins[index] != 0) continue;
    if (width > most) {
      for (var inside = start; inside < index; inside++) {
        // Korean ends its lines at spaces, however long the words are.
        final isKorean = kinds[inside] == _hangul;
        if (joins[inside] == kind && !isKorean) joins[inside] = 0;
      }
    }
    start = index + 1;
    width = 0;
  }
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

/// Where the ending in hiragana begins that a Japanese text has after its last word,
/// or [last] in place of a long one and of none.
int _startOfEnding(String text, Uint8List kinds, int last) {
  if (last >= text.length) return last;
  var start = text.length;
  while (start > 0 &&
      (kinds[start - 1] == _hiragana ||
          _marksAtEnd.contains(text.codeUnitAt(start - 1)))) {
    start--;
  }
  final length = text.length - start;
  return length < 2 || length > _longestEnding ? last : start;
}

/// 。？！
const Set<int> _marksAtEnd = {0x3002, 0xFF1F, 0xFF01};
const int _longestEnding = 7;

bool _isChineseOrJapanese(int unit) =>
    unit >= 0x3001 && unit <= 0x30FF ||
    unit >= 0x3400 && unit <= 0x9FFF ||
    unit >= 0xFF01 && unit <= 0xFF1F;
