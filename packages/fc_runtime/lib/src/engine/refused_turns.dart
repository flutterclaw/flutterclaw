import 'package:fc_llm/fc_llm.dart';

import '../api/session.dart';
import '../store/message_store.dart';
import '../store/state_store.dart';
import 'texts.dart';

// The filter of a provider reads the whole conversation. A request that it
// refused once would make it refuse every later message of the chat as well.

/// In the display data of the note of a failed turn: the model no longer gets
/// what belongs to that turn.
const String _leftOut = 'left_out';

Map<String, HistoryRow> _refusals(Iterable<HistoryRow> rows) => {
  for (final row in rows)
    if (row.message.displayKind == DisplayKind.failedTurn &&
        row.message.displayData['failure'] == LlmFailure.contentPolicy.name)
      ?row.turnId: row,
};

/// From now on leaves out the requests that a provider refused because of their
/// content. Returns whether there were any that it still got.
///
/// It is only done when a later message is refused too. Until then the filter
/// may have minded nothing but its own answer, and another model can still be
/// asked to go on with the request.
bool leaveOutRefusedTurns(StateStore store, String sessionId) {
  final notes = [
    for (final row in _refusals(store.messages.history(sessionId)).values)
      if (row.message.displayData[_leftOut] != true) row.message.id,
  ];
  store.transaction(() {
    for (final id in notes) {
      store.messages.addDisplayData(id, {_leftOut: true});
    }
  });
  return notes.isNotEmpty;
}

/// [rows] as the model gets them: with one line in place of each turn that is
/// left out.
List<HistoryRow> withoutLeftOut(List<HistoryRow> rows) => _without(rows, {
  for (final MapEntry(key: turnId, value: row) in _refusals(rows).entries)
    if (row.message.displayData[_leftOut] == true) turnId,
});

/// [rows] for a summary, without any turn that was refused. The summary would be
/// refused as well, or carry the words on for ever. [history] tells which turns
/// these are: their end can be in the part that stays.
List<HistoryRow> withoutRefused(
  List<HistoryRow> rows, {
  required Iterable<HistoryRow> history,
}) => _without(rows, _refusals(history).keys.toSet());

List<HistoryRow> _without(List<HistoryRow> rows, Set<String> turns) {
  if (turns.isEmpty) return rows;
  final used = <String, Set<String>>{};
  for (final row in rows) {
    if (row.message.role != 'tool') continue;
    if (row.effect == ToolEffect.notExecuted.column) continue;
    if (row.message.toolName case final name? when turns.contains(row.turnId)) {
      (used[row.turnId!] ??= {}).add(name);
    }
  }
  final told = <String>{};
  return [
    for (final row in rows)
      // A summary that was made during the turn stands for other turns as well.
      if (!turns.contains(row.turnId) ||
          row.message.displayKind == DisplayKind.compaction)
        row
      else if (told.add(row.turnId!))
        HistoryRow(
          message: MessageRecord(
            id: row.message.id,
            sessionId: row.message.sessionId,
            role: 'user',
            at: row.message.at,
            text: Nudge.refusedRequest(used[row.turnId]?.toList() ?? const []),
            turnId: row.turnId,
          ),
        ),
  ];
}
