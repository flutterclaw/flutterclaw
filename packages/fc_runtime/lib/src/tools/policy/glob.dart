/// A simple pattern where `*` stands for any text and `?` for one character.
/// Everything else is literal. Matches the whole text, ignoring case.
///
/// This is not a regular expression, because the texts come from a model: the
/// time grows with the length of the pattern times that of the text, never
/// faster.
final class Glob {
  Glob(String pattern) : _pattern = pattern.toLowerCase();

  final String _pattern;

  /// Whether it stands for one text only.
  bool get isLiteral => !_pattern.contains('*') && !_pattern.contains('?');

  bool matches(String text) {
    final subject = text.toLowerCase();
    var at = 0;
    var next = 0;
    // Where to go on after the last star when what follows it does not fit.
    var star = -1;
    var retry = 0;
    while (at < subject.length) {
      if (next < _pattern.length && _pattern[next] == '*') {
        star = next++;
        retry = at;
      } else if (next < _pattern.length &&
          (_pattern[next] == '?' || _pattern[next] == subject[at])) {
        next++;
        at++;
      } else if (star >= 0) {
        next = star + 1;
        at = ++retry;
      } else {
        return false;
      }
    }
    while (next < _pattern.length && _pattern[next] == '*') {
      next++;
    }
    return next == _pattern.length;
  }
}
