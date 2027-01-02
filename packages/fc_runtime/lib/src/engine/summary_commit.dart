import '../api/event.dart';
import '../api/session.dart';
import '../kernel/kernel.dart';
import '../store/message_store.dart';
import '../tools/policy/session_state.dart'
    show showsSecondHandText, showsUntrustedText;
import 'compaction_plan.dart';
import 'small_window.dart';
import 'summary_text.dart';
import 'texts.dart';
import 'tokens.dart';
import 'tool_memory.dart';

/// Puts [summary] in the place of the messages that [plan] replaces.
///
/// [isCrude] is for one made by rules. [onCommit] runs in the transaction that
/// makes the change.
MutationReceipt commitSummary(
  Kernel kernel,
  String sessionId, {
  required SessionChange change,
  required CompactionPlan plan,
  required String summary,
  required int window,
  required bool startsGeneration,
  bool isCrude = false,
  String? openRequest,
  String? turnId,
  void Function(MutationReceipt receipt)? onCommit,
}) {
  final store = kernel.store;
  final shown = isCrude ? markCrude(summary, kernel.say) : summary;
  late final SessionRecord session;
  late final MutationReceipt receipt;
  store.transaction(() {
    final frame = store.sessions.frame(sessionId);
    store.messages.compact(
      sessionId,
      firstKeptId: plan.firstKeptId,
      summary: MessageDraft(
        role: 'user',
        at: kernel.now,
        text: shown,
        apiText: summaryForModel(
          summary,
          openRequest: openRequest,
          todos: frame.todos,
          isSmall: isSmallWindow(window),
        ),
        displayKind: DisplayKind.compaction,
        displayData: {
          'replaced': plan.replaced.length,
          if (isCrude) crudeSummaryKey: true,
          // What strangers wrote lives on in the summary.
          if (showsUntrustedText(kernel, sessionId) ||
              showsSecondHandText(kernel, sessionId))
            MessageStore.untrustedKey: true,
        },
        turnId: turnId,
      ),
    );
    final frameTokens = switch (frame.system) {
      final system? => estimateFrame(system, [
        for (final tool in kernel.toolBox.described(
          frame.toolNames ?? const [],
        ))
          tool.spec,
      ]),
      null => 0,
    };
    store.sessions.unfreeze(sessionId);
    session = store.sessions.update(sessionId, {
      'context_tokens':
          frameTokens + estimateRows(store.messages.history(sessionId)),
    }, rewritesHistory: startsGeneration);
    receipt = MutationReceipt(
      sessionId: sessionId,
      revision: session.revision,
      generation: session.generation,
      change: change,
      removedMessages: plan.replaced.length,
      messageCount: plan.kept.length + 1,
      summary: shown,
    );
    onCommit?.call(receipt);
  });
  tellToolsOfHistory(kernel, sessionId);
  kernel.events.emit(
    (cursor) => SessionMutated(
      cursor: cursor,
      at: kernel.now,
      agentId: session.agentId,
      sessionId: sessionId,
      receipt: receipt,
      session: session,
    ),
  );
  return receipt;
}
