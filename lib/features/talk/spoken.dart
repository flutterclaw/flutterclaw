/// What the voice says in place of things that cannot be read aloud.
final class SpokenWords {
  const SpokenWords({required this.code, required this.table});

  /// "Some code, which you find in the chat."
  final String code;

  /// "A table with four rows."
  final String Function(int rows) table;
}

/// Turns Markdown into sentences that can be said, while it is being written.
///
/// A sentence is given out as soon as it is certain that nothing will change it.
/// Markers disappear, a link becomes its text, and code and tables become a few
/// words about them.
final class Spoken {
  Spoken(this._words);

  final SpokenWords _words;

  /// The line that is being written.
  String _line = '';

  /// Whether sentences at the beginning of [_line] have been given out. What
  /// follows is running text, however it begins.
  bool _isInText = false;

  /// Finished lines of the current paragraph that do not yet make a sentence.
  String _text = '';

  String? _fence;

  /// Rows of the current table, or null outside of one.
  int? _rows;

  /// Longer than this, a sentence is cut where the voice can take a breath.
  static const int _longest = 280;

  /// More text has arrived. Returns the sentences that are complete now.
  List<String> add(String piece) {
    final out = <String>[];
    _line += piece;
    while (true) {
      final end = _line.indexOf('\n');
      if (end < 0) break;
      final line = _line.substring(0, end);
      _line = _line.substring(end + 1);
      _takeLine(line, out);
    }
    _takeSentences(out);
    return out;
  }

  /// Nothing more will come. Returns what is left.
  List<String> finish() {
    final out = <String>[];
    _takeLine(_line, out);
    _line = '';
    if (_fence != null) out.add(_words.code);
    _fence = null;
    _endParagraph(out);
    return out;
  }

  static List<String> all(String markdown, SpokenWords words) {
    final spoken = Spoken(words);
    return [...spoken.add(markdown), ...spoken.finish()];
  }

  static final _fenceMark = RegExp(r'^\s{0,3}(`{3,}|~{3,})');
  static final _rule = RegExp(r'^\s{0,3}([-*_=])(\s*\1){2,}\s*$');
  static final _heading = RegExp(r'^\s{0,3}#{1,6}\s+');
  static final _bullet = RegExp(r'^\s*[-*+]\s+(\[[ xX]\]\s+)?');
  static final _number = RegExp(r'^\s*(\d{1,3})[.)]\s+');
  static final _quote = RegExp(r'^\s*(>\s?)+');
  static final _tableRule = RegExp(
    r'^\s*\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)*\|?\s*$',
  );

  void _takeLine(String line, List<String> out) {
    final wasInText = _isInText;
    _isInText = false;
    if (_fence case final fence?) {
      if (line.trim().startsWith(fence)) {
        _fence = null;
        out.add(_words.code);
      }
      return;
    }
    if (wasInText) return _addText(line, out);
    if (_fenceMark.firstMatch(line) case final mark?) {
      _endParagraph(out);
      _fence = mark[1];
      return;
    }
    final isRow = line.trimLeft().startsWith('|');
    if (_rows case final rows?) {
      if (isRow || line.contains('|')) {
        if (!_tableRule.hasMatch(line)) _rows = rows + 1;
        return;
      }
      _endParagraph(out);
    } else if (isRow) {
      _endParagraph(out);
      // The first row names the columns.
      _rows = 0;
      return;
    } else if (line.contains('|') && _tableRule.hasMatch(line)) {
      // The line above it was the head of a table without outer bars.
      _text = '';
      _rows = 0;
      return;
    }
    if (line.trim().isEmpty) return _endParagraph(out);
    if (_rule.hasMatch(line)) return _endParagraph(out);
    if (_heading.hasMatch(line)) {
      _endParagraph(out);
      _text = line
          .replaceFirst(_heading, '')
          .replaceFirst(RegExp(r'\s#+$'), '');
      return _endParagraph(out);
    }
    if (_startsParagraph(line)) _endParagraph(out);
    _addText(_unmarked(line), out);
  }

  bool _startsParagraph(String line) =>
      _bullet.hasMatch(line) || _number.hasMatch(line);

  /// Without what makes a line a quote or an item of a list. The number of an
  /// item is said, because people refer to it.
  String _unmarked(String line) => line
      .replaceFirst(_quote, '')
      .replaceFirst(_bullet, '')
      .replaceFirstMapped(_number, (match) => '${match[1]}: ');

  void _addText(String line, List<String> out) {
    _text = _text.isEmpty ? line.trim() : '$_text ${line.trim()}';
    for (var end = _endOfSentence(_text); end > 0;) {
      _say(_text.substring(0, end), out);
      _text = _text.substring(end).trimLeft();
      end = _endOfSentence(_text);
    }
  }

  void _endParagraph(List<String> out) {
    if (_rows case final rows?) {
      out.add(_words.table(rows));
      _rows = null;
    }
    final rest = _text;
    _text = '';
    _say(rest, out);
  }

  /// Gives out sentences of a line that is still being written, once it is clear
  /// that it is running text.
  void _takeSentences(List<String> out) {
    if (_fence != null) return;
    if (!_isInText) {
      final start = _line.trimLeft();
      final couldBeMore =
          start.length < 4 ||
          _rows != null ||
          start.startsWith(RegExp(r'[|`~#]')) ||
          _rule.hasMatch(start);
      if (couldBeMore) return;
    }
    while (true) {
      final fresh = _isInText || _text.isEmpty;
      final head = _isInText ? _line : _unmarked(_line);
      if (!_isInText && _startsParagraph(_line)) _endParagraph(out);
      final whole = fresh || _text.isEmpty ? head : '$_text $head';
      final end = _endOfSentence(whole);
      if (end <= 0) return;
      _say(whole.substring(0, end), out);
      _text = '';
      _line = whole.substring(end).trimLeft();
      _isInText = true;
    }
  }

  static final _stop = RegExp(r'''[.!?…]+["'”’»)*_~]*\s+(?=\S)|[。！？]+''');

  /// Ends with a word after which a period does not end a sentence, or with a
  /// single letter or a number.
  static final _shortened = RegExp(
    r'(?:^|[\s(])(?:\p{L}|\d+|\p{L}\.\s?\p{L}|Mr|Mrs|Ms|Dr|Prof|St|No|vs|etc|ca|approx|bzw|Nr|Sr|Sra|e\.g|i\.e)\.$',
    unicode: true,
    caseSensitive: false,
  );

  /// Where the first complete sentence of [text] ends, or 0.
  static int _endOfSentence(String text) {
    for (final match in _stop.allMatches(text)) {
      final before = text.substring(0, match.end).trimRight();
      if (_shortened.hasMatch(before)) continue;
      if (!_isWhole(before)) continue;
      if (match[0]!.startsWith('.') &&
          match.end < text.length &&
          _isLowercase(text[match.end])) {
        continue;
      }
      return match.end;
    }
    if (text.length <= _longest) return 0;
    final part = text.substring(0, _longest);
    for (final mark in ['; ', ': ', ', ', ' ']) {
      final at = part.lastIndexOf(mark);
      if (at > _longest ~/ 3 && _isWhole(part.substring(0, at))) {
        return at + mark.length;
      }
    }
    return 0;
  }

  static bool _isLowercase(String letter) =>
      letter.toLowerCase() == letter && letter.toUpperCase() != letter;

  /// Whether no link and no code begins in [text] without an end.
  static bool _isWhole(String text) =>
      text.lastIndexOf('[') <= text.lastIndexOf(']') &&
      text.lastIndexOf('](') <= text.lastIndexOf(')') &&
      '`'.allMatches(text).length.isEven;

  void _say(String markdown, List<String> out) {
    final text = _plain(markdown);
    // Punctuation alone makes a voice click or say "dot".
    if (text.contains(RegExp(r'[\p{L}\p{N}]', unicode: true))) out.add(text);
  }

  static final _image = RegExp(r'!\[([^\]]*)\]\([^)]*\)');
  static final _link = RegExp(r'\[([^\]]*)\]\([^)]*\)');
  static final _note = RegExp(r'\[\^[^\]]*\]');
  static final _address = RegExp(
    r'<?\bhttps?://(?:www\.)?([^\s/<>)]+)[^\s<>)]*>?',
  );
  static final _tag = RegExp(r'</?[a-zA-Z][^>]*>');
  static final _emphasis = RegExp(
    r'\*+|~~|`+|\$\$?|(?<![\p{L}\p{N}])_+|_+(?![\p{L}\p{N}])',
    unicode: true,
  );
  static final _picture = RegExp(
    r'[\p{Extended_Pictographic}\u{1F1E6}-\u{1F1FF}\u{1F3FB}-\u{1F3FF}\uFE0F\u200D]',
    unicode: true,
  );
  static final _spaces = RegExp(r'\s+');

  static String _plain(String markdown) => markdown
      .replaceAll(_note, '')
      .replaceAllMapped(_image, (match) => match[1]!)
      .replaceAllMapped(_link, (match) => match[1]!)
      .replaceAllMapped(_address, (match) => match[1]!)
      .replaceAll(_tag, ' ')
      .replaceAllMapped(RegExp(r'\\([!-/:-@\[-`{-~])'), (match) => match[1]!)
      .replaceAll(_emphasis, '')
      .replaceAll(_picture, '')
      .replaceAll(_spaces, ' ')
      .replaceAllMapped(RegExp(r' ([.,;:!?…])'), (match) => match[1]!)
      .trim();
}
