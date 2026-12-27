import 'dart:ui' show TextRange;

/// Finds words the way people type them: without looking at capitals and accents,
/// in any order, and from the first letters on.
final class SearchWords {
  SearchWords(String query)
    : _words = [
        for (final word in fold(query).split(_gap))
          if (word.isNotEmpty) word,
      ];

  static final _gap = RegExp(r'\s+');

  final List<String> _words;

  bool get isEmpty => _words.isEmpty;

  /// Whether every word is somewhere in [texts].
  bool isIn(Iterable<String?> texts) {
    if (isEmpty) return false;
    final all = [
      for (final text in texts)
        if (text != null) fold(text),
    ];
    return _words.every((word) => all.any((text) => _find(text, word) >= 0));
  }

  /// Where the words are in [text], in order and without overlaps.
  List<TextRange> rangesIn(String text) {
    final folded = fold(text);
    final found = <TextRange>[
      for (final word in _words)
        for (
          var at = _find(folded, word);
          at >= 0;
          at = _find(folded, word, at + word.length)
        )
          TextRange(start: at, end: at + word.length),
    ]..sort((a, b) => a.start.compareTo(b.start));
    final merged = <TextRange>[];
    for (final range in found) {
      if (merged.isNotEmpty && range.start <= merged.last.end) {
        final last = merged.removeLast();
        merged.add(
          TextRange(
            start: last.start,
            end: range.end > last.end ? range.end : last.end,
          ),
        );
      } else {
        merged.add(range);
      }
    }
    return merged;
  }

  /// One or two letters only count at the beginning of a word. In the middle they
  /// would be everywhere.
  static int _find(String text, String word, [int from = 0]) {
    for (
      var at = text.indexOf(word, from);
      at >= 0;
      at = text.indexOf(word, at + 1)
    ) {
      final isStart = at == 0 || !_letter.hasMatch(text[at - 1]);
      final isShort = word.length < 3 && _latin.hasMatch(word);
      if (isStart || !isShort) return at;
    }
    return -1;
  }

  static final _letter = RegExp(r'[\p{L}\p{N}]', unicode: true);

  /// Other scripts say more with one letter, and some have no gaps between words.
  static final _latin = RegExp(r'^[a-z0-9]+$');
}

/// [text] in small letters without accents. Every letter keeps its place, so that
/// a range in the result is the same range in [text].
String fold(String text) {
  final out = StringBuffer();
  for (final unit in text.codeUnits) {
    if (unit < 0x80) {
      out.writeCharCode(unit >= 0x41 && unit <= 0x5A ? unit + 0x20 : unit);
      continue;
    }
    final small = String.fromCharCode(unit).toLowerCase();
    final letter = small.length == 1 ? small : String.fromCharCode(unit);
    final plain = _accented.indexOf(letter);
    out.write(plain < 0 ? letter : _plain[plain]);
  }
  return out.toString();
}

const _accented = 'àáâãäåāăąçćčďèéêëēęěğìíîïīıłñńňòóôõöøōőřśšşșťțùúûüūůűųýÿžźż';
const _plain = 'aaaaaaaaacccdeeeeeeegiiiiiilnnnoooooooorssssttuuuuuuuuyyzzz';
