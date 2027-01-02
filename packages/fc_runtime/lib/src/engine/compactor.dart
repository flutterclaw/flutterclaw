import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../api/event.dart';
import '../api/session.dart';
import '../kernel/kernel.dart';
import '../store/message_store.dart';
import 'call_line.dart';
import 'compaction_plan.dart';
import 'history.dart';
import 'lease_keeper.dart';
import 'local_time.dart';
import 'memory_keeper.dart';
import 'refused_turns.dart';
import 'small_window.dart';
import 'summary_commit.dart';
import 'summary_text.dart';
import 'summary_writer.dart';
import 'tokens.dart';
import 'tool_memory.dart';
import 'turn.dart';

/// Keeps conversations inside the context window of their model.
///
/// The session keeps its id. The replaced messages stay readable and searchable,
/// and one summary takes their place for the model.
final class Compactor {
  Compactor(this._kernel);

  /// Summaries in a row that may fail to make room.
  static const int _maxInVain = 3;

  /// The share of the window from which on a crude summary is better than none.
  /// Below it the next call still fits, and a good one may be possible later.
  static const double _fullShare = 0.92;

  final Kernel _kernel;
  late final MemoryKeeper _memory = MemoryKeeper(_kernel);
  late final SummaryWriter _writer = SummaryWriter(_kernel);

  /// Whether the user wants older messages to be summarized.
  bool get isEnabled => _kernel.setting<bool>('compression.enabled', true);

  /// Also with summaries turned off, for one that the user asks for.
  int _triggerOf(int window) => compactionTrigger(
    window,
    _kernel.setting<num>('compression.threshold', 0.5).toDouble(),
  );

  /// Whether another summary could help [turn]. Without a limit, a conversation
  /// that stays too long whatever is done would be summarized for ever.
  bool mayTryAgain(Turn turn) => turn.compactions < _maxInVain;

  /// Shortens a conversation that no longer fits. False when it cannot.
  Future<bool> makeRoom(Turn turn) async =>
      mayTryAgain(turn) && await shrink(turn, isForced: true);

  /// The same for a long conversation that a provider refused without saying why.
  /// That it was too long is a guess, so nothing is given up for it that only a
  /// summary by a model would keep.
  Future<bool> makeRoomOnGuess(Turn turn) async =>
      _isLong(turn) &&
      mayTryAgain(turn) &&
      await shrink(turn, isForced: true, isGuess: true);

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

  /// Whether the conversation is so long that this can be why a provider refused
  /// it without saying so. A limit can also be one of the number of messages.
  bool _isLong(Turn turn) {
    final rows = _kernel.store.messages.history(turn.sessionId);
    final window = _kernel.models.info(turn.models.first).contextWindow;
    final frozen = turn.frozen;
    final used = contextTokensOf(
      rows,
      system: frozen.system,
      tools: frozen.tools,
      isCountStale: turn.isCountStale,
    );
    return rows.length >= 80 || used >= min(80000, window * 0.4);
  }

  /// Makes room before a model call when the window is getting full.
  Future<void> beforeCall(Turn turn) async {
    if (!isEnabled || turn.models.isEmpty) return;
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
  ///
  /// When no model can write the summary, the messages stay as they are for as
  /// long as they fit. Only then rules make one.
  Future<bool> shrink(
    Turn turn, {
    required bool isForced,
    bool isGuess = false,
    int? used,
  }) async {
    if (!isEnabled) return false;
    final window = _kernel.models.info(turn.models.first).contextWindow;
    final trigger = _triggerOf(window);
    bool mayUseRules(LlmException reason, int saved) =>
        !isGuess &&
        !SummaryWriter.isOutOfReach(reason) &&
        (isForced || (used ?? 0) - saved >= window * _fullShare);
    final resting = _writer.restingFor(turn.models, hasAnswered: isForced);
    // This is asked before every call, so there is nothing to tell.
    if (!isForced && resting != null && !mayUseRules(resting, 0)) return false;
    turn.feed.status(
      'compacting',
      _kernel.say('Summarizing the older messages'),
    );
    final saved = _shortenResults(turn);
    if (!isForced && used != null && used - saved < trigger * 0.7) {
      turn.feed.clearWaiting();
      return true;
    }
    if (resting != null && !mayUseRules(resting, saved)) {
      turn.feed.clearWaiting();
      return saved > 0;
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
    final replaced = _replacedBy(plan);
    final memory = _memory.start(
      turn.session,
      replaced: _worthKeeping(replaced, turn.models.first),
      models: turn.models,
      cancel: turn.cancel,
    );
    final source = SummarySource(replaced, today: today(_kernel));
    String summary;
    var isCrude = false;
    try {
      summary = await _writer.write(
        sessionId: turn.sessionId,
        source: source,
        models: turn.models,
        window: window,
        lease: turn.lease,
        cancel: turn.cancel,
        hasAnswered: isForced,
      );
    } on LlmException catch (error) {
      if (!mayUseRules(error, saved)) {
        _showRemembered(turn, await memory.stop());
        turn.feed.clearWaiting();
        return saved > 0;
      }
      summary = fallbackSummary(source, maxChars: min(8000, window ~/ 2));
      isCrude = true;
    } on Object {
      memory.drop();
      rethrow;
    }
    turn
      ..compactions += 1
      ..lostResults += 1
      ..isCountStale = true
      ..thaw();
    commitSummary(
      _kernel,
      turn.sessionId,
      change: const CompactSession(),
      plan: plan,
      summary: summary,
      isCrude: isCrude,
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
  List<HistoryRow> _worthKeeping(List<HistoryRow> replaced, ModelRef? model) =>
      model != null && isSmallModel(_kernel.models.info(model))
      ? const []
      : replaced;

  static List<HistoryRow> _replacedBy(CompactionPlan plan) =>
      withoutRefused(plan.replaced, history: [...plan.replaced, ...plan.kept]);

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
    turn
      ..isCountStale = true
      ..lostResults += 1;
    tellToolsOfHistory(_kernel, turn.sessionId);
    return saved;
  }

  /// Compacts a session at the user's request. [onCommit] runs in the
  /// transaction that makes the change, and also when there was nothing to do,
  /// but not for a preview, and not when no model could write the summary: the
  /// same request may try that again.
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
    final replaced = _replacedBy(plan);
    final memory = _memory.start(
      session,
      replaced: _worthKeeping(replaced, models.firstOrNull),
      models: models,
      cancel: cancel,
    );
    final String summary;
    try {
      summary = await _writer.write(
        sessionId: session.id,
        source: SummarySource(
          replaced,
          today: today(_kernel),
          focus: change.focus,
        ),
        models: models,
        window: window,
        lease: lease,
        cancel: cancel,
        skipsRest: true,
      );
    } on LlmException catch (error) {
      _storeRemembered(session, await memory.stop());
      final now = _kernel.store.sessions.require(session.id);
      return MutationReceipt(
        sessionId: now.id,
        revision: now.revision,
        generation: now.generation,
        change: change,
        status: MutationStatus.noop,
        messageCount: rows.length,
        failure: error,
      );
    } on Object {
      memory.drop();
      rethrow;
    }
    final receipt = commitSummary(
      _kernel,
      session.id,
      change: change,
      plan: plan,
      summary: summary,
      window: window,
      startsGeneration: true,
      onCommit: onCommit,
    );
    _storeRemembered(session, await memory.finish());
    return receipt;
  }

  void _storeRemembered(SessionRecord session, List<Remembered> remembered) {
    if (remembered.isEmpty) return;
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
}
