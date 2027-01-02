import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../api/event.dart';
import '../api/session.dart';
import '../kernel/kernel.dart';
import '../store/message_store.dart';
import '../tools/policy/session_state.dart'
    show showsSecondHandText, showsUntrustedText;
import 'call_line.dart';
import 'compaction_plan.dart';
import 'history.dart';
import 'lease_keeper.dart';
import 'local_time.dart';
import 'memory_keeper.dart';
import 'small_window.dart';
import 'summary_text.dart';
import 'summary_writer.dart';
import 'texts.dart';
import 'tokens.dart';
import 'turn.dart';

/// Keeps conversations inside the context window of their model.
///
/// The session keeps its id. The replaced messages stay readable and searchable,
/// and one summary takes their place for the model.
final class Compactor {
  Compactor(this._kernel);

  /// Summaries in a row that may fail to make room.
  static const int _maxInVain = 3;

  final Kernel _kernel;
  late final MemoryKeeper _memory = MemoryKeeper(_kernel);
  late final SummaryWriter _writer = SummaryWriter(_kernel);

  bool get _isEnabled => _kernel.setting<bool>('compression.enabled', true);

  /// Also with summaries turned off, for one that the user asks for.
  int _triggerOf(int window) => compactionTrigger(
    window,
    _kernel.setting<num>('compression.threshold', 0.5).toDouble(),
  );

  /// Whether another summary could help [turn]. Without a limit, a conversation
  /// that stays too long whatever is done would be summarized for ever.
  bool mayTryAgain(Turn turn) => turn.compactions < _maxInVain;

  /// Looks whether the last summary made room, after a model call that went
  /// well. Then the turn may be as long as it likes: only what does not help is
  /// counted.
  void checkRoom(Turn turn, LlmCompleted answer) {
    if (turn.compactions == 0) return;
    final trigger = _triggerOf(
      _kernel.models.info(turn.models.first).contextWindow,
    );
    final counted = answer.usage.contextTokens;
    if (counted > 0) {
      if (counted < trigger) turn.compactions = 0;
      return;
    }
    // Some servers count nothing. An estimate has to be well below.
    final frozen = turn.frozen;
    final estimated = contextTokensOf(
      _kernel.store.messages.history(turn.sessionId),
      system: frozen.system,
      tools: frozen.tools,
      isCountStale: true,
    );
    if (estimated < trigger * 0.7) turn.compactions = 0;
  }

  /// Makes room before a model call when the window is getting full.
  Future<void> beforeCall(Turn turn) async {
    if (!_isEnabled || turn.models.isEmpty) return;
    if (!mayTryAgain(turn)) return;
    final window = _kernel.models.info(turn.models.first).contextWindow;
    // Asked for first, because it may be stored now. After that, the history is
    // still the one that was read when the request is made.
    final frozen = turn.frozen;
    final used = contextTokensOf(
      _kernel.store.messages.history(turn.sessionId),
      system: frozen.system,
      tools: frozen.tools,
      isCountStale: turn.isCountStale,
    );
    if (used < _triggerOf(window)) return;
    await shrink(turn, isForced: false, used: used);
  }

  /// Shortens old tool results and, if that is not enough, replaces the older
  /// messages by a summary. [isForced] is for a provider that refused the
  /// request as too long. Returns whether the next request is shorter.
  Future<bool> shrink(Turn turn, {required bool isForced, int? used}) async {
    if (!_isEnabled) return false;
    final window = _kernel.models.info(turn.models.first).contextWindow;
    final trigger = _triggerOf(window);
    turn.feed.status(
      'compacting',
      _kernel.say('Summarizing the older messages'),
    );
    final saved = _shortenResults(turn);
    if (!isForced && used != null && used - saved < trigger * 0.7) {
      turn.feed.clearWaiting();
      return true;
    }
    final plan = planCompaction(
      _kernel.store.messages.history(turn.sessionId),
      window: window,
      trigger: trigger,
      minReplaced: isForced ? 1 : max(500, trigger ~/ 10),
      openRequestId: turn.userMessageId,
      round: turn.compactions,
    );
    if (plan == null) {
      turn.feed.clearWaiting();
      return saved > 0;
    }
    final memory = _memory.start(
      turn.session,
      replaced: _worthKeeping(plan, turn.models.first),
      models: turn.models,
      cancel: turn.cancel,
    );
    final String summary;
    try {
      summary = await _writer.write(
        sessionId: turn.sessionId,
        source: SummarySource(plan.replaced, today: today(_kernel)),
        models: turn.models,
        window: window,
        lease: turn.lease,
        cancel: turn.cancel,
      );
    } on Object {
      memory.drop();
      rethrow;
    }
    turn
      ..compactions += 1
      ..isCountStale = true
      ..thaw();
    _commit(
      turn.sessionId,
      change: const CompactSession(),
      plan: plan,
      summary: summary,
      window: window,
      openRequest: plan.takesOpenRequest ? _requestOf(turn) : null,
      turnId: turn.turnId,
      startsGeneration: false,
    );
    _showRemembered(turn, await memory.finish());
    turn.feed.clearWaiting();
    return true;
  }

  /// What is looked through for the memory. The question alone is too long for a
  /// small model.
  List<HistoryRow> _worthKeeping(CompactionPlan plan, ModelRef? model) =>
      model != null && isSmallModel(_kernel.models.info(model))
      ? const []
      : plan.replaced;

  /// Shows it the way the memory tool is shown when the model of the
  /// conversation uses it.
  void _showRemembered(Turn turn, List<Remembered> remembered) {
    if (remembered.isEmpty) return;
    final ids = _kernel.store.transaction(
      () => [
        for (final row in _memory.rowsOf(remembered, turnId: turn.turnId))
          turn.append(row),
      ],
    );
    for (final (index, (:call, :match, :result)) in remembered.indexed) {
      turn.feed
        ..toolStarted(
          callId: call.id,
          toolName: match.tool.name,
          arguments: match.arguments,
          summary: callLine(match, _kernel.say),
        )
        ..toolCompleted(
          callId: call.id,
          toolName: match.tool.name,
          arguments: match.arguments,
          result: result,
          duration: Duration.zero,
          messageId: ids[index + 1],
        );
    }
  }

  /// The message the turn answers, as the model read it. Its files are only
  /// named: the model can open them again.
  String _requestOf(Turn turn) {
    final row = _kernel.store.messages
        .ofTurn(turn.sessionId, turn.turnId)
        .where((row) => row.message.id == turn.userMessageId)
        .firstOrNull;
    return row == null ? turn.prompt.text : describeUserRow(row);
  }

  /// Returns the tokens it saved.
  int _shortenResults(Turn turn) {
    final messages = _kernel.store.messages;
    final rows = messages.history(turn.sessionId);
    final texts = shortenOldResults(rows);
    if (texts.isEmpty) return 0;
    var saved = 0;
    _kernel.store.transaction(() {
      for (final row in rows) {
        final text = texts[row.message.id];
        if (text == null) continue;
        saved += estimateTokens(row.modelText) - estimateTokens(text);
        messages.setModelText(row.message.id, text);
        if (row.message.media.isNotEmpty) messages.omitMedia(row.message.id);
      }
    });
    turn.isCountStale = true;
    return saved;
  }

  /// Compacts a session at the user's request. [onCommit] runs in the
  /// transaction that makes the change, and also when there was nothing to do,
  /// but not for a preview.
  Future<MutationReceipt> compactNow(
    SessionRecord session,
    CompactSession change, {
    required List<ModelRef> models,
    required LeaseKeeper lease,
    required CancelToken cancel,
    void Function(MutationReceipt receipt)? onCommit,
  }) async {
    final rows = _kernel.store.messages.history(session.id);
    final window = models.isEmpty
        ? 128000
        : _kernel.models.info(models.first).contextWindow;
    final plan = planCompaction(
      rows,
      window: window,
      trigger: _triggerOf(window),
      minReplaced: 1,
    );
    if (plan == null || change.previewOnly) {
      final receipt = MutationReceipt(
        sessionId: session.id,
        revision: session.revision,
        generation: session.generation,
        change: change,
        status: plan == null ? MutationStatus.noop : MutationStatus.preview,
        removedMessages: plan?.replaced.length ?? 0,
        messageCount: plan == null ? rows.length : plan.kept.length + 1,
      );
      if (!change.previewOnly) onCommit?.call(receipt);
      return receipt;
    }
    await lease.take(cancel);
    final memory = _memory.start(
      session,
      replaced: _worthKeeping(plan, models.firstOrNull),
      models: models,
      cancel: cancel,
    );
    final String summary;
    try {
      summary = await _writer.write(
        sessionId: session.id,
        source: SummarySource(
          plan.replaced,
          today: today(_kernel),
          focus: change.focus,
        ),
        models: models,
        window: window,
        lease: lease,
        cancel: cancel,
      );
    } on Object {
      memory.drop();
      rethrow;
    }
    final receipt = _commit(
      session.id,
      change: change,
      plan: plan,
      summary: summary,
      window: window,
      startsGeneration: true,
      onCommit: onCommit,
    );
    final remembered = await memory.finish();
    if (remembered.isNotEmpty) {
      _kernel.store.transaction(() {
        for (final row in _memory.rowsOf(remembered)) {
          _kernel.store.messages.append(session.id, row);
        }
      });
      _kernel.events.emit(
        (cursor) => SessionStateChanged(
          cursor: cursor,
          at: _kernel.now,
          agentId: session.agentId,
          sessionId: session.id,
          session: _kernel.store.sessions.require(session.id),
          pending: _kernel.store.admissions.open(session.id),
          queueHeld: _kernel.store.sessions.frame(session.id).queueHeld,
        ),
      );
    }
    return receipt;
  }

  MutationReceipt _commit(
    String sessionId, {
    required SessionChange change,
    required CompactionPlan plan,
    required String summary,
    required int window,
    required bool startsGeneration,
    String? openRequest,
    String? turnId,
    void Function(MutationReceipt receipt)? onCommit,
  }) {
    final store = _kernel.store;
    late final SessionRecord session;
    late final MutationReceipt receipt;
    store.transaction(() {
      final frame = store.sessions.frame(sessionId);
      store.messages.compact(
        sessionId,
        firstKeptId: plan.firstKeptId,
        summary: MessageDraft(
          role: 'user',
          at: _kernel.now,
          text: summary,
          apiText: summaryForModel(
            summary,
            openRequest: openRequest,
            todos: frame.todos,
            isSmall: isSmallWindow(window),
          ),
          displayKind: DisplayKind.compaction,
          displayData: {
            'replaced': plan.replaced.length,
            // What strangers wrote lives on in the summary.
            if (showsUntrustedText(_kernel, sessionId) ||
                showsSecondHandText(_kernel, sessionId))
              MessageStore.untrustedKey: true,
          },
          turnId: turnId,
        ),
      );
      final frameTokens = switch (frame.system) {
        final system? => estimateFrame(system, [
          for (final tool in _kernel.toolBox.described(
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
        summary: summary,
      );
      onCommit?.call(receipt);
    });
    _kernel.events.emit(
      (cursor) => SessionMutated(
        cursor: cursor,
        at: _kernel.now,
        agentId: session.agentId,
        sessionId: sessionId,
        receipt: receipt,
        session: session,
      ),
    );
    return receipt;
  }
}
