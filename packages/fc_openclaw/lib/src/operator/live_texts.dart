import '../models/run_event.dart';

/// What a connection has delivered of the answers being written.
///
/// The gateway sends the whole text of a run once for each connection, and
/// from then on only what is new. A chat opened later needs the same beginning:
/// the text it gets when it loads can be some words ahead of the events, which
/// would then repeat them.
final class LiveTexts {
  final Map<String, StringBuffer> _texts = {};
  int _epoch = 0;

  void add(ChatEvent event, int epoch) {
    if (epoch != _epoch) {
      _epoch = epoch;
      _texts.clear();
    }
    final id = event.scope.runId;
    switch (event) {
      case ChatDelta(:final delta, :final replaces, :final fullText):
        if (fullText != null || replaces) {
          _texts[id] = StringBuffer(fullText ?? delta);
        } else {
          // Without a beginning the text is of no use.
          _texts[id]?.write(delta);
        }
      case ChatEnded() || ChatFailed():
        _texts.remove(id);
      case ChatStatus() || ChatSideResult():
    }
  }

  /// All that connection [epoch] has delivered of [runId]; null if unknown.
  String? of(String runId, int epoch) =>
      epoch == _epoch ? _texts[runId]?.toString() : null;
}
