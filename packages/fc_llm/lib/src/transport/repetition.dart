/// Tells a model that is stuck from one that has much to say.
///
/// The rules and their numbers are those of Hermes (`repetition_guard.py`),
/// where they have proven themselves. They are careful: only long, literal
/// repetitions that make up most of a text count.
library;

/// A shorter text that was cut off repeats words without being a loop.
const int _minCut = 400;

/// A finished answer, or one that still runs, has to be this long. What people
/// ask for, such as a sentence fifty times, stays far below.
const int _minRunning = 16000;

/// Only the end of a text is looked at, so a look costs the same however long
/// the text has become.
const int _maxTail = 4 * _minRunning;

/// Far beyond the words that similar sentences, rows or lines of code share.
const int _window = 60;
const int _minRepeats = 5;
const double _dominance = 0.5;
const double _maxDistinctLines = 0.5;

const int _maxAnchors = 32;
const int _maxMatches = 8;

/// Whether the end of [text], an answer or its thoughts, is a loop. [isCut]
/// when it stopped at a limit, and the model would be asked for more of it.
bool endsInLoop(String text, {required bool isCut}) =>
    isCut && isRepetitive(_tailOf(text)) ||
    text.length >= _minRunning && isRunaway(_tailOf(text));

/// Whether the same piece, at least five times, covers half of [text].
bool isRepetitive(String text) {
  if (text.length < _minCut) return false;
  return _hasDominantLine(text) ||
      _hasDominantWindow(text) ||
      _hasDominantRun(text);
}

/// Like [isRepetitive], and most of the lines are the same too. Rows of a table
/// or of code share long beginnings, but each of them is another one.
bool isRunaway(String text) {
  if (!isRepetitive(text)) return false;
  final lines = _linesOf(text);
  return lines.length < _minRepeats ||
      lines.toSet().length <= lines.length * _maxDistinctLines;
}

/// [text] up to the end of the first round of its loop. This much is worth
/// sending back: the whole loop would cost the user with every later message,
/// and lead the model into it again.
String textBeforeLoop(String text) {
  final tail = _tailOf(text);
  final (:counts, :firsts) = _countWindows(tail);
  var most = _minRepeats - 1;
  int? start;
  for (final MapEntry(key: hash, value: count) in counts.entries) {
    if (count <= most) continue;
    most = count;
    start = firsts[hash];
  }
  var end = _minCut;
  if (start != null) {
    final piece = tail.substring(start, start + _window);
    end = text.indexOf(piece, text.indexOf(piece) + 1);
  }
  if (end < 0 || end >= text.length) return text;
  // A character outside of the basic plane has two halves.
  final isInside = (text.codeUnitAt(end) & 0xFC00) == 0xDC00;
  return text.substring(0, isInside ? end - 1 : end);
}

/// Looks at one channel of a stream, the text or the thoughts, while it grows.
/// A model that never stops reaches no other check.
final class LoopWatch {
  final StringBuffer _held = StringBuffer();
  int _length = 0;
  int _nextLook = _minRunning;

  /// Adds [delta]. True once the channel has become a loop.
  bool add(String delta) {
    _held.write(delta);
    _length += delta.length;
    if (_length < _nextLook) return false;
    _nextLook = _length + (_length < _maxTail ? _length : _maxTail);
    final tail = _tailOf('$_held');
    _held
      ..clear()
      ..write(tail);
    return isRunaway(tail);
  }
}

/// Counts the blanks at the end of the arguments of one call. About one request
/// in a hundred to some models ends in blanks without end, and each of them
/// looks like progress.
final class BlankWatch {
  static const int _limit = 4096;

  bool _isInString = false;
  bool _isEscaped = false;
  bool _hasLineBreak = false;
  int _run = 0;

  /// Adds [delta]. True once only blanks come. Inside a string they are content,
  /// unless they hold a raw line break, which JSON does not allow there.
  bool add(String delta) {
    for (final unit in delta.codeUnits) {
      switch (unit) {
        case 0x20 || 0x09 || 0x0D || 0x0A:
          _isEscaped = false;
          _run++;
          if (unit == 0x0D || unit == 0x0A) _hasLineBreak = true;
          if (_run >= _limit && (_hasLineBreak || !_isInString)) return true;
          continue;
        case _ when _isEscaped:
          _isEscaped = false;
        case 0x5C when _isInString:
          _isEscaped = true;
        case 0x22:
          _isInString = !_isInString;
      }
      _run = 0;
      _hasLineBreak = false;
    }
    return false;
  }
}

String _tailOf(String text) =>
    text.length <= _maxTail ? text : text.substring(text.length - _maxTail);

List<String> _linesOf(String text) => [
  for (final line in text.split('\n'))
    if (line.trim() case final trimmed when trimmed.isNotEmpty) trimmed,
];

/// The usual shape: one line that comes again and again.
bool _hasDominantLine(String text) {
  final counts = <String, int>{};
  for (final line in _linesOf(text)) {
    counts[line] = (counts[line] ?? 0) + 1;
  }
  return counts.entries.any(
    (entry) =>
        entry.value >= _minRepeats &&
        entry.value * entry.key.length >= text.length * _dominance,
  );
}

/// Finds loops whose rounds differ a little, by a number for example.
bool _hasDominantWindow(String text) {
  final needed = (text.length * _dominance / _window).ceil();
  final least = needed < _minRepeats ? _minRepeats : needed;
  return _countWindows(text).counts.values.any((count) => count >= least);
}

/// How often each piece of [_window] characters occurs, and where first. Pieces
/// are known by a rolling hash, because there is one for every character.
({Map<int, int> counts, Map<int, int> firsts}) _countWindows(String text) {
  const base = 1099511628211;
  final counts = <int, int>{};
  final firsts = <int, int>{};
  var hash = 0;
  var highest = 1;
  for (var i = 1; i < _window; i++) {
    highest *= base;
  }
  for (var i = 0; i < text.length; i++) {
    if (i >= _window) hash -= text.codeUnitAt(i - _window) * highest;
    hash = hash * base + text.codeUnitAt(i);
    if (i < _window - 1) continue;
    final count = counts[hash] ?? 0;
    if (count == 0) firsts[hash] = i - _window + 1;
    counts[hash] = count + 1;
  }
  return (counts: counts, firsts: firsts);
}

/// Finds long rounds, of which each window occurs too rarely. Where a piece
/// occurs again the distance may be the length of a round, and the run of such
/// rounds is followed in both directions.
bool _hasDominantRun(String text) {
  final last = text.length - _window;
  final step = ((last + _maxAnchors - 2) ~/ (_maxAnchors - 1)).clamp(1, last);
  final rejected = <({int start, int end, int period})>[];
  for (var start = 0; start < last + step; start += step) {
    final at = start < last ? start : last;
    final anchor = text.substring(at, at + _window);
    var from = at + 1;
    for (var i = 0; i < _maxMatches; i++) {
      final match = text.indexOf(anchor, from);
      if (match < 0) break;
      from = match + 1;
      final period = match - at;
      final isKnown = rejected.any(
        (run) => run.start <= at && at < run.end && period % run.period == 0,
      );
      if (isKnown) continue;
      final run = _runAround(text, at, period);
      final length = run.end - run.start;
      if (length >= _minRepeats * period &&
          length >= text.length * _dominance) {
        return true;
      }
      rejected.add((start: run.start, end: run.end, period: period));
    }
  }
  return false;
}

({int start, int end}) _runAround(String text, int at, int period) {
  var start = at;
  while (start > 0 &&
      text.codeUnitAt(start - 1) == text.codeUnitAt(start - 1 + period)) {
    start--;
  }
  var end = at + _window;
  while (end + period < text.length &&
      text.codeUnitAt(end) == text.codeUnitAt(end + period)) {
    end++;
  }
  return (start: start, end: end + period);
}
