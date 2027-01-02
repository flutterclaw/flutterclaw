import 'package:fc_llm/fc_llm.dart';

import '../api/tool.dart';
import 'compaction_plan.dart' show cutBefore;
import 'recovery.dart';
import 'texts.dart';
import 'turn.dart';
import 'turn_trace.dart';

/// Lets a turn go on that an earlier process had begun.
final class Resumption {
  Resumption(this._turn, this._trace);

  final Turn _turn;
  final TurnTrace _trace;
  final List<({ToolCallPart call, int messageId})> _lost = [];
  List<ToolCallPart> _openCalls = const [];

  /// Calls the model made that had not begun. They are made now.
  List<ToolCallPart> get openCalls => _openCalls;

  /// Puts the turn where it stood. Belongs in the transaction that claims it.
  void prepare({required String request}) {
    final wasOvertaken = _wasOvertaken();
    if (wasOvertaken) {
      // The model was told since that these calls are lost, and the user may
      // have changed their mind. So it decides again whether to make them.
      for (final call in _trace.openCalls) {
        final messageId = _turn.append(
          lostResult(
            _turn.kernel,
            callId: call.id,
            toolName: call.name,
            turnId: _turn.turnId,
          ),
        );
        _lost.add((call: call, messageId: messageId));
      }
    } else {
      _openCalls = _trace.openCalls;
    }
    if (wasOvertaken || !_trace.isRequestInSight) {
      _turn.appendNudge(
        Nudge.returnTo(
          cutBefore(request, _trace.isRequestInSight ? 500 : 8000),
        ),
      );
    }
    _turn
      ..modelCalls = _trace.modelCalls
      ..shown = _trace.shown
      ..shownReasoning = _trace.shownReasoning
      ..fragmentId = _trace.fragmentId
      ..fragmentText = _trace.fragmentText
      ..wasCut = _trace.wasCut;
  }

  /// Tells the clients about the results [prepare] stored.
  void announce() {
    for (final (:call, :messageId) in _lost) {
      _turn.feed.toolSkipped(
        callId: call.id,
        toolName: call.name,
        summary: call.name,
        result: ToolResult.error(ToolNote.lost(call.name)),
        messageId: messageId,
      );
    }
  }

  /// Whether another turn had its say since this one had its own. Every turn
  /// begins with a message in the role of the user, and so does one that goes
  /// on after it was overtaken.
  bool _wasOvertaken() {
    final latest = _trace.latestUserRowId ?? 0;
    return _turn.kernel.store.messages
        .history(_turn.sessionId)
        .any(
          (row) =>
              row.message.id > latest &&
              row.message.role == 'user' &&
              row.turnId != null &&
              row.turnId != _turn.turnId,
        );
  }
}
