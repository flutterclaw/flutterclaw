import 'package:fc_llm/fc_llm.dart';

import '../api/model_trouble.dart';
import '../api/session.dart';
import '../store/message_store.dart';
import 'answer_rows.dart';
import 'compactor.dart';
import 'model_call.dart';
import 'parts.dart';
import 'step.dart';
import 'texts.dart';
import 'turn.dart';

/// Goes on with the next model the user chose, and never comes back to this
/// one: it answers, though with nothing of use, and would do so for ever.
void handOver(Turn turn) {
  final useless = turn.models.first;
  turn
    ..switchModel(useless, turn.models[1], LlmFailure.incompleteResponse)
    ..models.remove(useless);
  turn.feed.status(
    'fallback',
    turn.kernel.say('Continuing with {model}', {
      'model': turn.models.first.model,
    }),
  );
}

/// Decides what an answer without text and without calls means.
final class EmptyAnswers {
  EmptyAnswers(this._turn, this._rows, this._compactor);

  final Turn _turn;
  final AnswerRows _rows;
  final Compactor _compactor;

  int _thinkingNudges = 0;
  int _retries = 0;
  bool _isNudgedAfterTools = false;
  bool _hadEndlessThoughts = false;
  bool _shouldThinkLess = false;

  /// Tools an agent uses after it has said what it had to say.
  static const Set<String> chores = {
    'memory',
    'todo_list',
    'skill_manage',
    'session_search',
  };

  /// An answer with something in it came.
  void reset() {
    _thinkingNudges = 0;
    _retries = 0;
    _isNudgedAfterTools = false;
    _hadEndlessThoughts = false;
  }

  /// Whether the request that is being made should do without thinking. True for
  /// one request only.
  bool takeLessThinking() {
    final result = _shouldThinkLess;
    _shouldThinkLess = false;
    return result;
  }

  Future<Step> handle(CallDone result) async {
    final turn = _turn;
    final rows = _turnRows;
    final afterTools = rows.lastOrNull?.message.role == 'tool';
    final said =
        (afterTools ? _saidBeforeChores(rows) : null) ?? _saidBeforeAsked(rows);
    final isFull = _isWindowFull(result.answer);
    final onlyThought =
        result.answer.finish == LlmFinish.length &&
        (isFull ||
            result.reasoning.trim().isNotEmpty ||
            result.answer.usage.output > 0);
    if (onlyThought && !_hadEndlessThoughts && said == null) {
      return _thinkLess(result, isFull: isFull);
    }
    if (turn.shown.trim().isNotEmpty) {
      return StepFinal(
        text: result.text,
        came: result.came,
        reasoning: result.reasoning,
        answer: result.answer,
      );
    }
    if (turn.prompt.isHidden && !rows.any((r) => r.message.role == 'tool')) {
      // Nobody asked anything, and the agent has nothing to add.
      return StepFinal(
        text: silentReply,
        reasoning: result.reasoning,
        answer: result.answer,
      );
    }
    _rows.bookOnly(result);
    if (said != null) return StepFinal(text: said.text, storedRowId: said.id);
    if (onlyThought) return _giveUpThinking(result, isFull: isFull);
    if (afterTools && !_isNudgedAfterTools) {
      _isNudgedAfterTools = true;
      turn.appendNudge(Nudge.emptyAfterTools);
      return const StepAgain();
    }
    if (result.reasoning.trim().isNotEmpty && _thinkingNudges < 2) {
      _thinkingNudges++;
      turn.appendNudge(Nudge.thinkingOnly);
      return const StepAgain();
    }
    final pauses = turn.kernel.turns.timings.emptyAnswerRetries;
    if (_retries < pauses.length) {
      _tellRetry();
      await turn.cancel.delay(pauses[_retries++]);
      return const StepAgain();
    }
    return _giveUp(
      result,
      const LlmException(
        LlmFailure.incompleteResponse,
        'The model answered nothing, several times.',
      ),
    );
  }

  /// The same request again would be thought to the limit again and cost as
  /// much. Without thinking, the limit is there for the answer.
  Future<Step> _thinkLess(CallDone result, {required bool isFull}) async {
    _hadEndlessThoughts = true;
    _shouldThinkLess = true;
    _rows.bookOnly(result);
    _tellRetry();
    if (isFull) {
      await _compactor.makeRoom(_turn);
    } else if (_turn.shown.isEmpty) {
      // Helps where the model cannot be told to think less.
      _turn.appendNudge(Nudge.thinkingOnly);
    }
    return const StepAgain();
  }

  Step _giveUpThinking(CallDone result, {required bool isFull}) => _giveUp(
    result,
    isFull
        ? const LlmException(
            LlmFailure.contextOverflow,
            'The conversation leaves the model no room for an answer.',
          )
        : const LlmException(
            LlmFailure.incompleteResponse,
            'The model used up its whole answer with thinking.',
            code: onlyThoughtCode,
          ),
  );

  Step _giveUp(CallDone result, LlmException why) {
    if (_turn.models.length > 1) {
      handOver(_turn);
      _hadEndlessThoughts = false;
      return const StepAgain();
    }
    final model = result.answer.model;
    throw TurnFailure(
      LlmException(
        why.failure,
        why.message,
        code: why.code,
        provider: model.provider,
        model: model.model,
      ),
    );
  }

  void _tellRetry() => _turn.feed.status(
    'retrying',
    _turn.kernel.say('The model gave no answer. Trying again.'),
  );

  /// Some servers say "length" for a full window too, and then only what they
  /// counted tells the difference.
  bool _isWindowFull(LlmCompleted answer) =>
      answer.fillsWindow ||
      answer.usage.total >=
          _turn.kernel.models.info(_turn.models.first).contextWindow;

  List<HistoryRow> get _turnRows =>
      _turn.kernel.store.messages.ofTurn(_turn.sessionId, _turn.turnId);

  /// The text that was taken for an announcement, when the model has nothing to
  /// add to it.
  MessageRecord? get saidBeforeAsked => _saidBeforeAsked(_turnRows);

  /// The text that was taken for an announcement. When the model has nothing to
  /// do and nothing to add, or has nothing to tell now, it was the reply after all.
  static MessageRecord? _saidBeforeAsked(List<HistoryRow> rows) {
    if (rows.length < 2) return null;
    final said = rows[rows.length - 2].message;
    return const {
              Nudge.announcedAction,
              Nudge.announcedActionUnseen,
            }.contains(rows.last.message.text) &&
            said.role == 'assistant' &&
            said.text.trim().isNotEmpty
        ? said
        : null;
  }

  /// The text after which a turn that ends with [rows] did nothing but
  /// housekeeping. When the model has nothing to add to it, it was the reply.
  static MessageRecord? _saidBeforeChores(List<HistoryRow> rows) {
    for (final HistoryRow(:message) in rows.reversed) {
      if (message.role == 'tool') continue;
      final calls = message.toolCalls;
      final isChore =
          calls.isNotEmpty && calls.every((c) => chores.contains(c.name));
      if (!isChore) return null;
      if (message.text.trim().isNotEmpty) return message;
    }
    return null;
  }
}
