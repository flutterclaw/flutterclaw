/// Joins the rest of an answer to what people have read before the connection
/// broke.
///
/// A model that is asked to go on often begins with its last sentence again, or
/// with a new word and no blank before it. The first is left out, and the second
/// gets a line of its own. Whether a word goes on in its middle cannot be known.
/// What was cut off by an output limit goes on exactly there and needs none of
/// this.
final class AnswerSeam {
  AnswerSeam(this._shown);

  /// Less than this can be the same by chance.
  static const int leastRepeated = 32;

  /// How far back a repetition is looked for. Nobody sees it while it arrives,
  /// so this is also the most that is held back.
  static const int mostRepeated = 300;

  final String _shown;
  late final List<String> _endings = [
    for (
      var length = _shown.length < mostRepeated ? _shown.length : mostRepeated;
      length >= leastRepeated;
      length--
    )
      _shown.substring(_shown.length - length),
  ];
  String _held = '';
  bool _isDecided = false;

  /// What can be shown now that [delta] has arrived.
  String add(String delta) {
    if (_isDecided) return delta;
    _held += delta;
    final mayBeRepeated = _endings.any(
      (ending) => ending.length > _held.length && ending.startsWith(_held),
    );
    return _held.isEmpty || mayBeRepeated ? '' : end();
  }

  /// What is left to show when nothing more comes.
  String end() {
    if (_isDecided) return '';
    _isDecided = true;
    for (final ending in _endings) {
      if (_held.startsWith(ending)) return _held.substring(ending.length);
    }
    return _isBlankAt(_shown, _shown.length - 1) || _isBlankAt(_held, 0)
        ? _held
        : '\n$_held';
  }

  /// True also where there is nothing.
  static bool _isBlankAt(String text, int place) =>
      place < 0 || place >= text.length || text[place].trim().isEmpty;
}
