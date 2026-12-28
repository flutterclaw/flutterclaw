import '../../../local/this_phone.dart';

/// A document of an agent while the user writes in it. The agent may write in it
/// as well, and neither may lose what the other one has written without being
/// asked.
final class DocumentDraft {
  DocumentDraft(this._home, this.agentId, this.document);

  final PhoneAgents _home;
  final String agentId;
  final AgentDocument document;

  /// What *Undo* brings back: the text before the user has written.
  String _original = '';

  /// What the text of the user was made from, or was saved as.
  String _base = '';

  /// What the agent has written while the user was writing too.
  String? get theirs => _theirs;
  String? _theirs;

  /// Whether there is something to undo.
  bool get hasSaved => _base != _original;

  /// Whether [save] has replaced something of the agent that the user has not
  /// seen.
  bool get hasReplaced => _hasReplaced;
  bool _hasReplaced = false;

  Future<String> _read() => _home.readDocument(agentId, document);

  /// The text to show.
  Future<String> load() async => _begin(await _read());

  String _begin(String text) {
    _theirs = null;
    _hasReplaced = false;
    return _original = _base = text;
  }

  /// Looks whether the document has changed under the hands of the user, who has
  /// written [text] by now. Returns another text to show in place of it, as long
  /// as the user has not begun to write.
  Future<String?> look(String text) async {
    final now = await _read();
    if (now == _base || now == text) {
      _base = now;
      _theirs = null;
      return null;
    }
    if (text == _base) return _begin(now);
    _theirs = now;
    return null;
  }

  /// The user has seen what the agent wrote and prefers their own text.
  void keepMine() => _begin(_theirs ?? _base);

  /// The user takes the text of the agent. Returns it.
  String takeTheirs() => _begin(_theirs ?? _base);

  /// Writes [text] if that changes anything.
  Future<void> save(String text) async {
    if (text == _base) return;
    final now = await _read();
    if (now != text) {
      try {
        await _home.writeDocument(agentId, document, text, base: now);
      } on Trouble catch (trouble) {
        if (trouble.kind != TroubleKind.changed) rethrow;
        // Written by the agent in this very moment. What it wrote is read first,
        // so that *Undo* can bring it back.
        return save(text);
      }
      if (now != _base) {
        _original = now;
        _hasReplaced = true;
      }
    }
    _base = text;
    _theirs = null;
  }

  /// Brings back what was there before [save]. Throws `TroubleKind.changed` if
  /// somebody has written something else since then.
  Future<void> undo() async {
    await _home.writeDocument(agentId, document, _original, base: _base);
    _begin(_original);
  }
}
