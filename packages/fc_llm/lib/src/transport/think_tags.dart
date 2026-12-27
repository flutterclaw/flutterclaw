/// Separates `<think>…</think>` at the beginning of an answer from the answer.
///
/// Local servers without a reasoning parser send thoughts as ordinary text.
/// Only a leading block counts: later on it may be something the user asked
/// for.
final class ThinkTagFilter {
  static const List<(String, String)> _tags = [
    ('<think>', '</think>'),
    ('<thinking>', '</thinking>'),
  ];

  String _held = '';
  String? _closing;
  bool _settled = false;
  bool _trimsStart = false;

  /// Splits [text] into pieces of thought and of answer. A tag cut in two by
  /// the stream is held back until the rest arrives.
  List<(bool isThought, String text)> add(String text) {
    if (_settled) return _answer(text);
    _held += text;
    final closing = _closing;
    if (closing != null) return _insideThought(closing);
    final start = _held.trimLeft();
    for (final (open, close) in _tags) {
      if (start.startsWith(open)) {
        _closing = close;
        _held = start.substring(open.length);
        return _insideThought(close);
      }
      if (open.startsWith(start)) return const [];
    }
    return _release(thought: false);
  }

  List<(bool, String)> _insideThought(String closing) {
    final end = _held.indexOf(closing);
    if (end >= 0) {
      final thought = _held.substring(0, end);
      final answer = _held.substring(end + closing.length);
      _held = '';
      _settled = true;
      _trimsStart = true;
      return [if (thought.isNotEmpty) (true, thought), ..._answer(answer)];
    }
    var keep = 0;
    for (var n = closing.length - 1; n > 0; n--) {
      if (_held.endsWith(closing.substring(0, n))) {
        keep = n;
        break;
      }
    }
    final ready = _held.substring(0, _held.length - keep);
    _held = _held.substring(_held.length - keep);
    return [if (ready.isNotEmpty) (true, ready)];
  }

  /// The blank lines between the block and the answer are dropped.
  List<(bool, String)> _answer(String text) {
    final shown = _trimsStart ? text.trimLeft() : text;
    if (shown.isEmpty) return const [];
    _trimsStart = false;
    return [(false, shown)];
  }

  List<(bool, String)> _release({required bool thought}) {
    final text = _held;
    _held = '';
    if (!thought) _settled = true;
    return [if (text.isNotEmpty) (thought, text)];
  }

  /// Whatever was held back when the stream ended.
  List<(bool isThought, String text)> finish() =>
      _release(thought: _closing != null && !_settled);
}
