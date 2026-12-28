import 'hermes_chat.dart';

/// Reads the rest of a long output of a tool when somebody opens its step.
final class WholeOutputs {
  WholeOutputs(this._chat);

  final HermesChat _chat;

  /// The rows that are on their way.
  final Set<int> _reading = {};

  Future<void> read(String stepId) async {
    final row = _chat.book.outputs.rowOf(stepId);
    if (row == null || !_reading.add(row)) return;
    final (line, chat) = (_chat.around.line, _chat.ref);
    try {
      final whole = await line.attempt(
        () =>
            line.api.sessions.message(chat.chatId, row, profile: chat.agentId),
      );
      if (_chat.book.outputs.show(stepId, whole)) _chat.view.show();
    } finally {
      _reading.remove(row);
    }
  }
}
