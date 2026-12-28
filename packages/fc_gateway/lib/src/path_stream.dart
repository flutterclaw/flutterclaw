import 'dart:math';

/// Takes the directories of the phone out of text that arrives piece by piece,
/// with the same result as if it had arrived as one.
///
/// What could be the beginning of a path waits for the next piece; all other
/// text leaves at once.
final class PathStream {
  /// [clean] takes the [paths] out of a whole text.
  PathStream(this._clean, {required this._paths});

  final String Function(String text) _clean;
  final List<String> _paths;
  String _held = '';

  /// What may leave of the text so far. Empty while everything has to wait.
  String add(String piece) {
    final text = _held.isEmpty ? piece : '$_held$piece';
    final cut = _cutOf(text);
    _held = text.substring(cut);
    return cut == 0 ? '' : _clean(text.substring(0, cut));
  }

  /// What waited. To be called when no more text can belong to what came
  /// before: at the end of a segment or a turn.
  String close() {
    final rest = _held;
    _held = '';
    return rest.isEmpty ? '' : _clean(rest);
  }

  /// Where [text] can be divided so that no path is in both parts, or has what
  /// decides about it in the other one.
  int _cutOf(String text) {
    var cut = _openFrom(text);
    var before = -1;
    while (cut != before) {
      before = cut;
      for (final path in _paths) {
        // A path that reaches the cut stays with what follows it: a slash, or
        // a character that makes it another name.
        final at = text.indexOf(path, max(0, cut - path.length));
        if (at >= 0 && at < cut) cut = at;
      }
    }
    return cut;
  }

  /// Where a path begins that the text so far does not finish.
  int _openFrom(String text) {
    for (var at = text.indexOf('/'); at >= 0; at = text.indexOf('/', at + 1)) {
      final left = text.length - at;
      for (final path in _paths) {
        if (left <= path.length && path.startsWith(text.substring(at))) {
          return at;
        }
      }
    }
    return text.length;
  }
}
