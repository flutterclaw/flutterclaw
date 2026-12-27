import '../../../local/this_phone.dart';

/// Changes single entries of what an agent remembers.
///
/// The phone keeps the entries as one list, and the agent writes in it too. So
/// every change is made to what is there at that moment, and an entry is found
/// by its text and not by its place.
final class MemoryEditor {
  const MemoryEditor(this._home, this._agentId);

  /// Between two entries stands a line with only a sign.
  static const int _separator = 3;

  final PhoneAgents _home;
  final String _agentId;

  Future<Memories> read(AgentDocument document) =>
      _home.memories(_agentId, document);

  Future<void> _change(
    AgentDocument document,
    List<String> Function(List<String> entries) edit,
  ) async {
    final now = await read(document);
    final entries = edit([...now.entries]);
    if (_excess(now, entries) > 0) throw const Trouble(TroubleKind.tooLarge);
    await _home.setMemories(_agentId, document, entries);
  }

  /// Newer entries stand at the end, as those of the agent do. What it knows
  /// already is not added again.
  ///
  /// This and [replace] throw `TroubleKind.tooLarge` when there is no room, and
  /// the phone refuses what looks like a secret or an instruction.
  Future<void> add(AgentDocument document, String text) =>
      _change(document, (entries) => _withOnce(entries, clean(text)));

  /// Throws `TroubleKind.changed` when the agent has changed [old] itself.
  Future<void> replace(AgentDocument document, String old, String text) =>
      _change(document, (entries) {
        final index = _indexOf(entries, old);
        return _withOnce(entries..removeAt(index), clean(text), index);
      });

  /// Returns the place it had, for [putBack].
  Future<int> remove(AgentDocument document, String text) async {
    var index = 0;
    await _change(document, (entries) {
      index = _indexOf(entries, text);
      return entries..removeAt(index);
    });
    return index;
  }

  Future<void> putBack(AgentDocument document, String text, int index) =>
      _change(document, (entries) => _withOnce(entries, text, index));

  static List<String> _withOnce(
    List<String> entries,
    String text, [
    int? index,
  ]) => entries.contains(text)
      ? entries
      : (entries
          ..insert((index ?? entries.length).clamp(0, entries.length), text));

  static int _indexOf(List<String> entries, String text) {
    final index = entries.indexOf(text);
    if (index < 0) throw const Trouble(TroubleKind.changed);
    return index;
  }

  /// How much [entries] take up, counted as the phone does.
  static int sizeOf(List<String> entries) => entries.isEmpty
      ? 0
      : entries.fold(
          -_separator,
          (sum, entry) => sum + entry.runes.length + _separator,
        );

  /// How many characters are too many once [text] stands in place of [old], or
  /// below the others without it. 0 when it fits.
  static int excess(Memories now, String text, {String? old}) => _excess(now, [
    for (final entry in now.entries)
      if (entry != old) entry,
    clean(text),
  ]);

  /// A list that was too long before may get shorter in steps.
  static int _excess(Memories now, List<String> next) {
    final size = sizeOf(next);
    return size > now.limit && size > sizeOf(now.entries)
        ? size - now.limit
        : 0;
  }

  /// Without the sign that separates entries in the file, which would make two of
  /// one.
  static String clean(String text) =>
      text.split('\n').where((line) => line.trim() != '§').join('\n').trim();
}
