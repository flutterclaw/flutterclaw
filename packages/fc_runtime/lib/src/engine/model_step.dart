import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:logging/logging.dart';

import '../api/event.dart';
import '../api/model_trouble.dart';
import '../api/principal.dart';
import '../tools/pipeline/json_repair.dart';
import 'announced_action.dart';
import 'answer_rows.dart';
import 'compactor.dart';
import 'empty_answers.dart';
import 'history.dart';
import 'model_call.dart';
import 'network_wait.dart';
import 'refused_files.dart';
import 'request_repair.dart';
import 'silence.dart';
import 'step.dart';
import 'texts.dart';
import 'thinking/asked_effort.dart';
import 'turn.dart';
import 'turn_pictures.dart';

final Logger _log = Logger('fc.engine.model');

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
  late final RequestRepair _repair = RequestRepair(_turn, _files, _compactor);
  late final EmptyAnswers _empty = EmptyAnswers(_turn, _rows, _compactor);
  late final TurnPictures _pictures = TurnPictures(_turn);

  int _continuations = 0;
  int _cutCallAnswers = 0;
  int _unreadableAnswers = 0;
  int _announcements = 0;
  bool _isNudgedForCall = false;
  bool _isLastCall = false;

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
    await _pictures.copyNew();
    final token = turn.lease.guard(turn.cancel);
    turn.interruptibleCall = token;
    final wasOnline = kernel.host.status.isOnline;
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
            onAnswer: (model) => turn.answeredBy.add(model.provider),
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
              effort: _empty.takeLessThinking()
                  ? ReasoningEffort.none
                  : turn.askedEffort ?? turn.chosenEffort,
              temperature: turn.agent.temperature,
              maxOutputTokens: turn.agent.maxOutputTokens,
              pacing: turn.pacing,
              answeredBy: {...turn.answeredBy},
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
      CallFailed() => _failed(result, wasOnline: wasOnline),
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
      _rows.setAside(result);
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

  Future<Step> _failed(CallFailed result, {required bool wasOnline}) async {
    final turn = _turn;
    turn.modelCalls++;
    final failure = result.error.failure;
    if (failure == LlmFailure.contentPolicy && _repair.leaveOutRefused()) {
      return _againWithoutRefused(result);
    }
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
      // Nothing is lost with a copy, so it comes before all that is left out.
      case LlmFailure.payloadTooLarge
          when _freshStart(await _pictures.copyOriginals()):
      // There was room until the newest files came. No summary makes up for a
      // PDF with hundreds of pages.
      case LlmFailure.contextOverflow || LlmFailure.payloadTooLarge
          when _files.dropTooLarge(onlyNew: true):
      case LlmFailure.payloadTooLarge
          when _freshStart(await _pictures.copySmaller()) ||
              _freshStart(_pictures.leaveOut()) ||
              _files.dropTooLarge():
      case LlmFailure.imageTooLarge
          when _freshStart(await _pictures.copyOriginals(isAboutOne: true)) ||
              _freshStart(await _pictures.copySmaller()) ||
              _freshStart(_pictures.leaveOut(isAboutOne: true)) ||
              // Providers say the same of a recording or a video.
              _files.leaveOut():
      case LlmFailure.imageCorrupt when _repair.omitMedia():
      case LlmFailure.imageRefused
          when _repair.omitPictures() || _files.leaveOut():
      case LlmFailure.contextOverflow || LlmFailure.payloadTooLarge
          when await _compactor.makeRoom(_turn):
      case LlmFailure.contextOverflow || LlmFailure.payloadTooLarge
          when _files.dropTooLarge():
      // Before the state of the provider, which would be lost for nothing.
      case LlmFailure.formatError when _files.leaveOutNamed(message):
      // A refusal in words we do not know. Left in, the pictures would make
      // every later message of the chat fail as well. They come first: without
      // its thoughts the model would work worse for nothing.
      case LlmFailure.formatError when _repair.omitPicturesNamedIn(message):
      // A history that is refused once is refused for ever. The state of the
      // provider is all in it that can be left out without a loss for the user.
      case LlmFailure.replayInvalid || LlmFailure.formatError
          when _repair.dropReplay():
      case LlmFailure.formatError when _files.leaveOut(onlyNew: true):
      case LlmFailure.formatError
          when await _repair.shortenOnGuess(result.error):
      case LlmFailure.network
          when await waitForNetwork(turn, wasOnline: wasOnline):
        turn.modelCalls--;
        return const StepAgain();
      case LlmFailure.contextOverflow when _compactor.isEnabled:
        throw TurnFailure(result.error.copyWith(code: noRoomCode));
      default:
        throw TurnFailure(result.error);
    }
  }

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

  /// Files that were left out on trial come back when the request [hasChanged]
  /// in another way.
  bool _freshStart(bool hasChanged) {
    if (hasChanged) _files.bringBack();
    return hasChanged;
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
    if (answer.isLoop && result.text.trim().isNotEmpty) return _stuck(result);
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
    if (result.text.trim().isEmpty) return _empty.handle(result);
    final heard = readSilence(_turn.shown + result.text, _turn.silence);
    if (heard.isSilent) {
      if (heard.text.isNotEmpty) return _final(result);
      if (_empty.saidBeforeAsked case final said?) {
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
      // No guess, because the model said itself that the answer is missing.
      (result.answer.isUnfinished ||
          _turn.exchange == null &&
              !_turn.prompt.isHidden &&
              _turn.frozen.tools.isNotEmpty &&
              announcesAction(_turn.shown + result.text));

  String get _announcementNudge => switch (_turn.by.surface) {
    Surface.scheduled ||
    Surface.subagent ||
    Surface.peer => Nudge.announcedActionUnseen,
    _ => Nudge.announcedAction,
  };

  StepFinal _final(CallDone result) => StepFinal(
    text: result.text,
    came: result.came,
    reasoning: result.reasoning,
    answer: result.answer,
  );

  /// The provider stopped the answer because of its content.
  Step _refused(CallDone result) {
    if (_repair.leaveOutRefused()) {
      _turn.kernel.store.transaction(() => _turn.book(result.answer));
      _turn.announceUsage(result.answer, isStored: false);
      return _againWithoutRefused(result);
    }
    _endWith(
      result,
      LlmFailure.contentPolicy,
      'The provider stopped the answer because of its content rules.',
    );
  }

  /// The model only repeats itself. Asked to go on, it would repeat itself
  /// further, and another model cannot take back what was shown.
  Never _stuck(CallDone result) {
    _turn.isPartialLoop = true;
    _endWith(
      result,
      LlmFailure.incompleteResponse,
      'The model began to repeat itself, so its answer was cut off.',
      code: loopCode,
    );
  }

  /// Ends the turn with a failure and keeps what was shown of the answer.
  Never _endWith(
    CallDone result,
    LlmFailure failure,
    String message, {
    String? code,
  }) {
    final turn = _turn;
    final answer = result.answer;
    turn.kernel.store.transaction(() => turn.book(answer));
    turn.announceUsage(answer, isStored: false);
    _keepPartial(result);
    throw TurnFailure(
      LlmException(
        failure,
        message,
        code: code,
        provider: answer.model.provider,
        model: answer.model.model,
      ),
    );
  }

  /// The provider may have minded an earlier request and not this one. What it
  /// had said so far is for people only.
  Step _againWithoutRefused(CallResult result) {
    if (result.text.isNotEmpty) _rows.setAside(result);
    return const StepAgain();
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
        if (!await _compactor.makeRoom(_turn)) return _atOutputLimit(result);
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
      handOver(_turn);
    } else if (result.answer.fillsWindow) {
      await _compactor.makeRoom(_turn);
    }
    return const StepAgain();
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
    _empty.reset();
    _isNudgedForCall = false;
    return StepTools(calls);
  }
}
