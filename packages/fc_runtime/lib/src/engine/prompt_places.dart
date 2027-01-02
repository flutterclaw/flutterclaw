import '../api/interaction.dart';
import '../api/principal.dart';
import '../api/prompt.dart';
import '../api/tool.dart';
import '../store/state_store.dart';

/// Where a question of the agent belongs, and for whom it is.
typedef PromptPlace = ({String sessionId, int generation, PromptOrigin origin});

final class PromptPlaces {
  const PromptPlaces(this._store);

  final StateStore _store;

  /// Whom a subagent works for in the end.
  Principal? parentOf(Principal by) => switch (by.subagentSessionId) {
    final sessionId? =>
      _store.subagents.chainOf(sessionId).lastOrNull?.parentPrincipal,
    null => null,
  };

  /// The user watches the conversation behind a subagent, not the subagent's
  /// own.
  PromptPlace of(ToolContext context) {
    final asker = parentOf(context.principal) ?? context.principal;
    final own = context.sessionId;
    if (own == null) {
      return (sessionId: '', generation: 0, origin: PromptOrigin(asker: asker));
    }
    final top = _store.subagents.chainOf(own).lastOrNull;
    final id = top?.parentSessionId ?? own;
    return (
      sessionId: id,
      generation: _store.sessions.find(id)?.generation ?? 0,
      origin: PromptOrigin(
        asker: asker,
        reportsTo: top == null ? _targetOfTurnIn(own) : top.deliver,
        helpersTask: top == null
            ? null
            : _store.sessions.find(own)?.title ?? '',
      ),
    );
  }

  DeliveryTarget? _targetOfTurnIn(String sessionId) {
    final running = _store.admissions
        .open(sessionId)
        .where((admission) => admission.status == AdmissionStatus.started)
        .firstOrNull;
    return running == null
        ? null
        : _store.admissions.promptOf(running.id).deliver;
  }
}
