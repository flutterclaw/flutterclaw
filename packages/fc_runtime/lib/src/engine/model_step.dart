import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:logging/logging.dart';

import '../api/event.dart';
import '../api/model_trouble.dart';
import '../api/principal.dart';
import '../api/session.dart';
import '../store/message_store.dart';
import '../tools/pipeline/json_repair.dart';
import 'announced_action.dart';
import 'answer_rows.dart';
import 'compactor.dart';
import 'history.dart';
import 'model_call.dart';
import 'parts.dart';
import 'refused_files.dart';
import 'silence.dart';
import 'texts.dart';
import 'thinking/asked_effort.dart';
import 'turn.dart';

final Logger _log = Logger('fc.engine.model');

/// What the turn does after a model call.
sealed class Step {
  const Step();
}

/// Call the model again; the history says why.
final class StepAgain extends Step {
  const StepAgain();
}

/// The answer is stored and asks for tools.
final class StepTools extends Step {
  const StepTools(this.calls);

  final List<ToolCallPart> calls;
}

/// The model is done.
final class StepFinal extends Step {
  const StepFinal({
    required this.text,
    String? came,
    this.reasoning = '',
    this.answer,
    this.storedRowId,
  }) : came = came ?? text;

  /// Text of this call. What was shown before it is in [Turn.shown].
  final String text;

  /// What the model wrote, see [CallResult.came].
  final String came;
  final String reasoning;

  /// Null when the answer is stored already.
  final LlmCompleted? answer;

  /// Set when an earlier segment turned out to be the reply. [text] is then the
  /// whole of it.
  final int? storedRowId;
}

/// Calls the model and decides what its answer, or its failure, means.
final class ModelStep {
  ModelStep(this._turn, this._compactor);

  static const int _maxContinuations = 4;
  static const int _maxUnreadable = 4;
  static const int _maxAnnouncements = 2;

  final Turn _turn;
  final Compactor _compactor;
  late final AnswerRows _rows = AnswerRows(_turn);
  late final RefusedFiles _files = RefusedFiles(_turn);

  int _continuations = 0;
  int _cutCallAnswers = 0;
  int _unreadableAnswers = 0;
  int _thinkingNudges = 0;
  int _emptyAnswers = 0;
  int _announcements = 0;
  bool _isNudgedAfterTools = false;
  bool _isNudgedForCall = false;
  bool _hasOmittedMedia = false;
  bool _hasDroppedReplay = false;
  bool _isLastCall = false;

  /// Tools an agent uses after it has said what it had to say.
  static const Set<String> chores = {
    'memory',
    'todo_list',
    'skill_manage',
    'session_search',
  };

  Future<Step> run() async {
    final turn = _turn;
    if (turn.models.isEmpty) {
      throw const TurnFailure(
        LlmException(LlmFailure.notConfigured, 'No model is set up yet.'),
      );
    }
    final isLimit = turn.modelCalls >= turn.maxCalls;
    if ((turn.isOutOfTime || isLimit || turn.isStuck) && !_isLastCall) {
      _isLastCall = true;
      // The tools stay in the request: without them the prompt cache would be
      // lost, and some providers refuse a history with calls but no tools.
      turn.appendNudge(
        turn.isOutOfTime
            ? Nudge.timeLimit
            : isLimit
            ? Nudge.callLimit
            : Nudge.goingInCircles,
      );
    }
    final kernel = turn.kernel;
    final info = kernel.models.info(turn.models.first);
    // The model of a call answers with its own voice and effort.
    turn.askedEffort = turn.exchange == null ? askedEffort(turn, info) : null;
    final token = turn.lease.guard(turn.cancel);
    turn.interruptibleCall = token;
    final CallResult result;
    try {
      result =
          await ModelCall(
            kernel,
            turn.feed,
            before: turn.shown,
            wasCut: turn.wasCut,
            silence: turn.silence,
            onModelChanged: (change) =>
                turn.switchModel(change.from, change.to, change.error.failure),
            generate: turn.exchange?.generate,
          ).run(
            LlmRequest(
              models: [...turn.models],
              system: turn.frozen.system,
              tools: turn.frozen.tools,
              messages: buildMessages(
                kernel.store.messages.history(turn.sessionId),
                info,
                files: _files.onTrial,
              ),
              cancel: token,
              sessionId: turn.sessionId,
              effort: turn.askedEffort ?? turn.chosenEffort,
              temperature: turn.agent.temperature,
              maxOutputTokens: turn.agent.maxOutputTokens,
              pacing: turn.pacing,
            ),
          );
    } finally {
      turn.interruptibleCall = null;
      turn.lease.unguard(token);
    }
    if (result is! CallCut) turn.isRedirected = false; // It came too late.
    if (result is CallDone || result.text.isNotEmpty) _files.settle();
    return switch (result) {
      CallCut() => _cut(result),
      CallFailed() => _failed(result),
      CallDone() => _done(result),
    };
  }

  Step _cut(CallCut result) {
    if (_turn.cancel.isCancelled) {
      _keepPartial(result);
      _turn.cancel.throwIfCancelled();
    }
    if (_turn.isRedirected) {
      _turn.isRedirected = false;
      _rows.redirect(result);
    } else if (result.text.isNotEmpty) {
      // The system put us to sleep. That is nobody's fault, so it does not
      // count towards the continuations.
      _rows.addPiece(result, Nudge.networkCut);
    }
    return const StepAgain();
  }

  void _keepPartial(CallResult result) {
    _turn
      ..partialText = result.text
      ..partialReasoning = result.reasoning;
  }

  Future<Step> _failed(CallFailed result) async {
    final turn = _turn;
    turn.modelCalls++;
    final failure = result.error.failure;
    if (result.came.isNotEmpty) {
      if (_isTransient(failure) && _continuations < _maxContinuations) {
        _continuations++;
        turn.lease.madeProgress();
        _rows.addPiece(result, Nudge.networkCut);
        return const StepAgain();
      }
      _keepPartial(result);
      throw TurnFailure(result.error);
    }
    final message = result.error.message;
    switch (failure) {
      // There was room until the newest files came. No summary makes up for a
      // PDF with hundreds of pages.
      case LlmFailure.contextOverflow || LlmFailure.payloadTooLarge
          when _files.dropTooLarge(onlyNew: true):
      case LlmFailure.payloadTooLarge ||
              LlmFailure.imageTooLarge ||
              LlmFailure.imageCorrupt
          when _omitMedia():
      case LlmFailure.imageRefused
          when _omitRefusedPictures() || _files.leaveOut():
      case LlmFailure.contextOverflow || LlmFailure.payloadTooLarge
          when await _makeRoom():
      case LlmFailure.contextOverflow || LlmFailure.payloadTooLarge
          when _files.dropTooLarge():
      // Before the state of the provider, which would be lost for nothing.
      case LlmFailure.formatError when _files.leaveOutNamed(message):
      // A refusal in words we do not know. Left in, the pictures would make
      // every later message of the chat fail as well. They come first: without
      // its thoughts the model would work worse for nothing.
      case LlmFailure.formatError
          when _aboutPictures.hasMatch(message) && _omitRefusedPictures():
      // A history that is refused once is refused for ever. The state of the
      // provider is all in it that can be left out without a loss for the user.
      case LlmFailure.replayInvalid || LlmFailure.formatError
          when _dropReplay():
      case LlmFailure.formatError when _files.leaveOut(onlyNew: true):
        turn.modelCalls--;
        return const StepAgain();
      default:
        throw TurnFailure(result.error);
    }
  }

  Future<bool> _makeRoom() async =>
      _compactor.mayTryAgain(_turn) &&
      await _compactor.shrink(_turn, isForced: true);

  static bool _isTransient(LlmFailure failure) => switch (failure) {
    LlmFailure.network ||
    LlmFailure.timeout ||
    LlmFailure.tls ||
    LlmFailure.serverError ||
    LlmFailure.overloaded ||
    LlmFailure.rateLimit ||
    LlmFailure.upstreamRateLimit ||
    LlmFailure.incompleteResponse => true,
    _ => false,
  };

  bool _omitMedia() {
    if (_hasOmittedMedia) return false;
    _hasOmittedMedia = true;
    return omitMedia(_turn.kernel.store, _turn.sessionId);
  }

  static final RegExp _aboutPictures = RegExp(
    r'\b(?:images?|image_url|pictures?|vision|multimodal|media)\b',
    caseSensitive: false,
  );

  bool _omitRefusedPictures() {
    final hadAny = omitRefusedPictures(_turn.kernel.store, _turn.sessionId);
    if (hadAny) {
      _log.info('The model refused pictures, so they are left out');
      _files.bringBack();
    }
    return hadAny;
  }

  bool _dropReplay() {
    if (_hasDroppedReplay) return false;
    _hasDroppedReplay = true;
    final hadAny = dropReplay(_turn.kernel.store, _turn.sessionId);
    if (hadAny) {
      _log.warning('The state of earlier answers was refused');
      _files.bringBack();
    }
    return hadAny;
  }

  Future<Step> _done(CallDone result) async {
    final turn = _turn;
    turn.modelCalls++;
    turn.lease.madeProgress();
    final answer = result.answer;
    _compactor.checkRoom(turn, answer);
    final calls = answer.message.toolCalls.toList();
    if (answer.finish == LlmFinish.contentFilter) {
      return _refused(result);
    }
    if (_isLastCall) return _lastAnswer(result);
    if (answer.finish == LlmFinish.length) {
      final cut = [for (final call in calls) call.name, ...answer.cutCalls];
      if (cut.isNotEmpty) return _cutCalls(result, cut);
      if (result.came.trim().isNotEmpty) return _cutText(result);
    }
    if (calls.isNotEmpty) {
      final readable = [for (final call in calls) _repaired(call)];
      return readable.every(_isReadable)
          ? _runCalls(result, readable)
          : _unreadableCalls(result, readable);
    }
    if (answer.finish == LlmFinish.toolCalls && !_isNudgedForCall) {
      _isNudgedForCall = true;
      _rows.closeAndAsk(result, Nudge.missingToolCall);
      return const StepAgain();
    }
    if (result.text.trim().isEmpty) return _empty(result);
    final heard = readSilence(_turn.shown + result.text, _turn.silence);
    if (heard.isSilent) {
      if (heard.text.isNotEmpty) return _final(result);
      if (_saidBeforeAsked(_turnRows) case final said?) {
        _rows.bookOnly(result);
        return StepFinal(text: said.text, storedRowId: said.id);
      }
    }
    if (_onlyAnnounces(result)) {
      _announcements++;
      _rows.closeAndAsk(result, _announcementNudge);
      return const StepAgain();
    }
    return _final(result);
  }

  /// Counted for the whole turn. A wrong guess costs a model call and shows one
  /// more line, so it is not made where nobody asked for anything.
  bool _onlyAnnounces(CallDone result) =>
      _announcements < _maxAnnouncements &&
      _turn.exchange == null &&
      !_turn.prompt.isHidden &&
      _turn.frozen.tools.isNotEmpty &&
      announcesAction(_turn.shown + result.text);

  String get _announcementNudge => switch (_turn.by.surface) {
    Surface.scheduled ||
    Surface.subagent ||
    Surface.peer => Nudge.announcedActionUnseen,
    _ => Nudge.announcedAction,
  };

  List<HistoryRow> get _turnRows =>
      _turn.kernel.store.messages.ofTurn(_turn.sessionId, _turn.turnId);

  StepFinal _final(CallDone result) => StepFinal(
    text: result.text,
    came: result.came,
    reasoning: result.reasoning,
    answer: result.answer,
  );

  /// The provider stopped the answer because of its content.
  Never _refused(CallDone result) {
    final turn = _turn;
    turn.kernel.store.transaction(() => turn.book(result.answer));
    turn.announceUsage(result.answer, isStored: false);
    _keepPartial(result);
    throw TurnFailure(
      LlmException(
        LlmFailure.contentPolicy,
        'The provider stopped the answer because of its content rules.',
        provider: result.answer.model.provider,
        model: result.answer.model.model,
      ),
    );
  }

  /// After the limit of calls was reached, only text counts.
  Step _lastAnswer(CallDone result) {
    // This call is counted already.
    final isLimit = !_turn.isOutOfTime && _turn.modelCalls > _turn.maxCalls;
    if (isLimit) _turn.limit = TurnLimit.steps;
    if (result.text.trim().isNotEmpty || _turn.shown.trim().isNotEmpty) {
      return _final(result);
    }
    _rows.bookOnly(result);
    throw TurnFailure(
      LlmException(
        LlmFailure.incompleteResponse,
        _turn.isOutOfTime
            ? 'The time for this turn was over before the agent gave an answer.'
            : isLimit
            ? 'The agent used all ${_turn.maxCalls} steps of this turn without '
                  'giving an answer.'
            : 'The agent only repeated itself and stopped without giving an '
                  'answer.',
        code: stepLimitCode,
      ),
    );
  }

  Future<Step> _cutText(CallDone result) async {
    if (_continuations >= _maxContinuations) return _atOutputLimit(result);
    if (result.answer.fillsWindow) {
      // The rest would be cut again at once. Without room, this is the answer.
      try {
        if (!await _makeRoom()) return _atOutputLimit(result);
      } on Object {
        _keepPartial(result);
        rethrow;
      }
    }
    _continuations++;
    _rows.addPiece(result, Nudge.outputLimit);
    return const StepAgain();
  }

  Step _atOutputLimit(CallDone result) {
    _turn.limit = TurnLimit.output;
    return _final(result);
  }

  /// A call that was cut off never runs, not even when its arguments happen to
  /// be readable. The model hears that it was too large for the output limit.
  Future<Step> _cutCalls(CallDone result, List<String> names) async {
    final isGivenUp = _cutCallAnswers >= _maxContinuations;
    if (isGivenUp && _turn.models.length < 2) {
      _turn.limit = TurnLimit.output;
      _rows.bookOnly(result);
      throw const TurnFailure(
        LlmException(
          LlmFailure.incompleteResponse,
          'The model kept writing tool calls that are longer than its output '
          'limit.',
          code: cutCallCode,
        ),
      );
    }
    _cutCallAnswers++;
    _rows.closeAndAsk(result, Nudge.cutToolCall(names));
    if (isGivenUp) {
      _handOver();
    } else if (result.answer.fillsWindow) {
      await _makeRoom();
    }
    return const StepAgain();
  }

  /// Goes on with the next model the user chose, and never comes back to this
  /// one: it answers, though with nothing of use, and would do so for ever.
  void _handOver() {
    final turn = _turn;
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

  static bool _isReadable(ToolCallPart call) =>
      call.argumentsJson.trim().isEmpty ||
      tryDecodeJsonObject(call.argumentsJson) != null;

  /// What the model meant is stored, shown and sent back to it. A provider would
  /// refuse the whole history for what it wrote.
  static ToolCallPart _repaired(ToolCallPart call) {
    if (_isReadable(call)) return call;
    final text = repairedJsonObject(call.argumentsJson);
    if (text == null) return call;
    _log.info('The arguments of ${call.name} were repaired');
    return ToolCallPart(id: call.id, name: call.name, argumentsJson: text);
  }

  /// The first time may be bad luck. After that, the model hears what is wrong.
  Step _unreadableCalls(CallDone result, List<ToolCallPart> calls) {
    _unreadableAnswers++;
    if (_unreadableAnswers == 1) {
      if (AnswerRows.visibleTextOf(result).trim().isNotEmpty) {
        _rows.closeAndAsk(result, Nudge.invalidArguments);
        return const StepAgain();
      }
      _rows.bookOnly(result);
      return const StepAgain();
    }
    _rows.addUnreadableCalls(result, calls, isReadable: _isReadable);
    if (_unreadableAnswers >= _maxUnreadable) {
      throw const TurnFailure(
        LlmException(
          LlmFailure.incompleteResponse,
          'The model kept writing tool calls that cannot be read.',
        ),
      );
    }
    return const StepAgain();
  }

  Step _runCalls(CallDone result, List<ToolCallPart> original) {
    final calls = _rows.addCalls(result, original);
    _continuations = 0;
    _cutCallAnswers = 0;
    _unreadableAnswers = 0;
    _thinkingNudges = 0;
    _emptyAnswers = 0;
    _isNudgedAfterTools = false;
    _isNudgedForCall = false;
    return StepTools(calls);
  }

  Future<Step> _empty(CallDone result) async {
    final turn = _turn;
    if (turn.shown.trim().isNotEmpty) return _final(result);
    final rows = _turnRows;
    final afterTools = rows.lastOrNull?.message.role == 'tool';
    if (turn.prompt.isHidden && !rows.any((r) => r.message.role == 'tool')) {
      // Nobody asked anything, and the agent has nothing to add.
      return StepFinal(
        text: silentReply,
        reasoning: result.reasoning,
        answer: result.answer,
      );
    }
    _rows.bookOnly(result);
    if (_saidBeforeChores(rows) case final said? when afterTools) {
      return StepFinal(text: said.text, storedRowId: said.id);
    }
    if (_saidBeforeAsked(rows) case final said?) {
      return StepFinal(text: said.text, storedRowId: said.id);
    }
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
    if (_emptyAnswers < pauses.length) {
      turn.feed.status(
        'retrying',
        _turn.kernel.say('The model gave no answer. Trying again.'),
      );
      await turn.cancel.delay(pauses[_emptyAnswers++]);
      return const StepAgain();
    }
    if (turn.models.length > 1) {
      _handOver();
      return const StepAgain();
    }
    throw TurnFailure(
      LlmException(
        LlmFailure.incompleteResponse,
        'The model answered nothing, several times.',
        provider: result.answer.model.provider,
        model: result.answer.model.model,
      ),
    );
  }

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
