import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:logging/logging.dart';

import '../api/channel.dart';
import '../api/event.dart';
import '../api/model_trouble.dart';
import '../api/principal.dart';
import '../api/prompt.dart';
import '../api/stand_in.dart';
import '../kernel/kernel.dart';
import '../services/cron/cron_result.dart' show CronResult;
import '../store/message_store.dart';
import '../store/stored_replay.dart';
import 'corrections.dart';
import 'goal.dart';
import 'goals.dart';
import 'parts.dart';
import 'safe_pictures.dart';
import 'silence.dart';
import 'step.dart';
import 'texts.dart';
import 'turn.dart';

final Logger _log = Logger('fc.engine.turn');

/// Why a turn stopped, for the results of the tools that were cut short.
String describeStop(StopReason reason) => switch (reason) {
  StopReason.user => 'The user stopped it.',
  StopReason.newMessage => 'The user sent a new message.',
  StopReason.shutdown => 'The app was closed.',
  StopReason.thermal => 'The phone was too hot.',
  StopReason.sessionDeleted => 'The conversation was deleted.',
  StopReason.timeLimit => timeIsOver,
};

/// The row that tells the user why a turn has no answer, with what the app needs
/// for its "Continue" action. The model never reads it.
///
/// What is stored outlives a change of the language, so [text] is for developers.
/// `storedTrouble` says it to people.
MessageDraft failureNote(
  Kernel kernel, {
  required String failure,
  required String text,
  required String turnId,
  StopReason? cause,
  LlmException? error,
  ModelRef? model,
}) => MessageDraft(
  role: 'assistant',
  at: kernel.now,
  text: text,
  displayKind: DisplayKind.failedTurn,
  displayData: {
    'failure': failure,
    'can_continue': true,
    'cause': ?cause?.name,
    'provider': ?(error?.provider ?? model?.provider),
    'model': ?(error?.model ?? model?.model),
    'status': ?error?.status,
    'code': ?error?.code,
    'limit_ends_at': ?error?.limitEndsAt?.epochSeconds,
  },
  turnId: turnId,
);

/// Makes a partial answer visible. Returns its row, or null when there was none.
/// People keep all that was shown; of a loop the model gets one round back.
int? storePartial(
  Kernel kernel, {
  required String sessionId,
  required String turnId,
  required String shown,
  required String partial,
  required String reasoning,
  required int? fragmentId,
  required String fragmentText,
  required String finish,
  ModelRef? model,
  bool isLoop = false,
}) {
  final messages = kernel.store.messages;
  final text = shown + partial;
  if (text.trim().isEmpty) return null;
  if (partial.trim().isEmpty && fragmentId != null) {
    messages.reveal(
      fragmentId,
      text: shown,
      apiText: fragmentText,
      finish: finish,
    );
    return fragmentId;
  }
  return messages.append(
    sessionId,
    withSafePictures(
      kernel,
      sessionId,
      MessageDraft(
        role: 'assistant',
        at: kernel.now,
        text: text,
        apiText: isLoop || isRunaway(partial)
            ? textBeforeLoop(partial)
            : shown.isEmpty
            ? null
            : partial,
        reasoning: reasoning.isEmpty ? null : reasoning,
        finish: finish,
        model: model,
        turnId: turnId,
      ),
    ),
  );
}

/// Says in the conversation that a turn was stopped while a tool worked or
/// before it said anything. The model does not see this row, and clients that do
/// not know it show nothing. Without it the turn would look like one that still
/// runs. Returns its number, or null when the turn has ended with words.
int? markStopped(
  Kernel kernel, {
  required String sessionId,
  required String turnId,
}) {
  final messages = kernel.store.messages;
  final last = messages.ofTurn(sessionId, turnId).lastOrNull?.message;
  if (last?.role == 'assistant' && last!.toolCalls.isEmpty) return null;
  return messages.append(
    sessionId,
    MessageDraft(
      role: 'assistant',
      at: kernel.now,
      finish: 'interrupted',
      displayKind: DisplayKind.hidden,
      turnId: turnId,
    ),
  );
}

/// Ends a turn: stores how, and then tells everybody.
final class TurnEnd {
  TurnEnd(this._turn);

  final Turn _turn;

  Kernel get _kernel => _turn.kernel;
  late final Goals _goals = Goals(_kernel);

  /// The reply, the end of the prompt and the message to the channel are stored
  /// together, so none of them can exist without the others.
  void completed(StepFinal step) {
    // In case the reply cannot be stored: the end then still carries it.
    final turn = _turn
      ..partialText = step.text
      ..partialReasoning = step.reasoning;
    final isRepeated = step.storedRowId != null;
    final said = isRepeated ? step.text : turn.shown + step.text;
    final heard = readSilence(said, turn.silence);
    final isSilent = heard.isSilent;
    final whole = isSilent ? said : heard.text;
    final answer = step.answer;
    final reasoning = turn.shownReasoning + step.reasoning;
    final ownMedia =
        answer?.message.parts.whereType<MediaPart>().toList() ?? const [];
    final isUnattended = turn.silence == SilenceRule.unattended;
    final media = [
      if (!isSilent) ...ownMedia,
      // The model was told that they go with its answer, whatever that is. A
      // routine that is silent sends nothing at all.
      if (!isSilent || !isUnattended) ...turn.deliverables,
    ];
    final model = answer?.model ?? turn.lastModel;
    final standIn = isSilent ? null : turn.standInFor(model);
    final shownWith = {
      ...?turn.notesFor(model)?.toJson(),
      StandIn.key: ?standIn?.toJson(),
    };
    late final int replyId;
    _kernel.store.transaction(() {
      replyId =
          step.storedRowId ??
          turn.append(
            MessageDraft(
              role: 'assistant',
              at: _kernel.now,
              text: whole,
              apiText: turn.shown.isEmpty ? null : step.came,
              media: ownMedia,
              reasoning: reasoning.isEmpty ? null : reasoning,
              replay: answer == null
                  ? null
                  : StoredReplay.of(answer.message, text: step.came),
              finish: answer?.finish.name,
              model: answer?.model,
              usage: answer?.usage,
              // What a routine has held back can be read in its chat.
              displayKind: isSilent && (!isUnattended || heard.text.isEmpty)
                  ? DisplayKind.hidden
                  : null,
              displayData: shownWith,
              turnId: turn.turnId,
            ),
          );
      if (step.storedRowId != null && shownWith.isNotEmpty) {
        _kernel.store.messages.addDisplayData(replyId, shownWith);
      }
      if (isSilent && isUnattended) {
        // Its chat can be read, and nobody has to.
        _kernel.store.sessions.update(turn.sessionId, {
          'last_read_at': _kernel.now.epochSeconds,
        });
      }
      if (answer != null) turn.book(answer);
      _returnNotes();
      _settle(AdmissionOutcome.completed);
      _deliver(!isSilent && _isForAnswer(whole) ? whole : '', media);
      // Which model it was and why is nobody's business but the owner's.
      if (standIn != null &&
          standIn.isNews &&
          turn.by.canApprove &&
          turn.by.surface == Surface.directMessage) {
        _deliver(standIn.describe(_kernel.say), const []);
      }
      turn.goesOn = _goals.completed(turn, whole);
    });
    turn.isOver = true;
    if (answer != null) turn.announceUsage(answer, isStored: true);
    turn.complete(
      TurnStatus.complete,
      text: isSilent ? '' : whole,
      reasoning: reasoning,
      media: media,
      replyMessageId: replyId,
      isSilent: isSilent,
      repeatsSegment: isRepeated,
      standIn: standIn,
    );
    _finish();
  }

  /// After Stop, or because the process is about to end.
  void interrupted() {
    final turn = _turn;
    final reason = turn.stopReason ?? StopReason.shutdown;
    final replyId = _tryStore(() {
      var id = _storePartial('interrupted');
      final isExplained =
          reason == StopReason.shutdown || reason == StopReason.thermal;
      if (id == null && !isExplained) {
        id = markStopped(
          _kernel,
          sessionId: turn.sessionId,
          turnId: turn.turnId,
        );
      }
      if (reason != StopReason.sessionDeleted) {
        returnCorrections(_kernel, turn.claim.admission);
      }
      turn.storeNotes();
      if (isExplained) {
        turn.append(
          failureNote(
            _kernel,
            failure: 'interrupted',
            text: describeStop(reason),
            cause: reason,
            turnId: turn.turnId,
          ),
        );
      }
      _settle(AdmissionOutcome.interrupted);
      if (pauseAfter(reason) case final pause?) _goals.cutShort(turn, pause);
      return id;
    });
    turn.complete(
      TurnStatus.interrupted,
      text: turn.shown + turn.partialText,
      reasoning: turn.shownReasoning + turn.partialReasoning,
      replyMessageId: replyId,
    );
    _finish();
  }

  void failed(LlmException failure) {
    final turn = _turn;
    final error = withLimitEnd(failure, _kernel.now);
    final replyId = _tryStore(() {
      final id = _storePartial('error');
      returnCorrections(_kernel, turn.claim.admission);
      turn
        ..storeNotes()
        ..append(
          failureNote(
            _kernel,
            failure: error.failure.name,
            text: error.message,
            turnId: turn.turnId,
            error: error,
            model: turn.lastModel,
          ),
        );
      _settle(AdmissionOutcome.failed);
      // A person who wrote on a channel would otherwise wait for ever.
      if (turn.by.surface == Surface.directMessage &&
          (!turn.prompt.isHidden || Goals.isOwn(turn.prompt))) {
        _deliver(_apology(error), const []);
      }
      _goals.cutShort(turn, GoalPause.failed);
      return id;
    });
    turn.complete(
      TurnStatus.error,
      text: turn.shown + turn.partialText,
      reasoning: turn.shownReasoning + turn.partialReasoning,
      replyMessageId: replyId,
      failure: error,
    );
    _finish();
  }

  /// The reason is only for the owner. Others hear whether trying again helps,
  /// and after how long: their clocks may be in another zone.
  String _apology(LlmException error) {
    final say = _kernel.say;
    if (_turn.by.canApprove) {
      return modelTrouble(error, say, time: _kernel.time);
    }
    if (limitLeft(error, _kernel.now) case final left?) {
      final time = left < const Duration(days: 1)
          ? left
          : Duration(hours: (left.inMinutes / 60).ceil());
      return say('I cannot answer at the moment. Try again in {time}.', {
        'time': say.length(time),
      });
    }
    return needsUser(error.failure)
        ? say('I cannot answer at the moment.')
        : say(
            'Something went wrong and I could not answer. Try again in a '
            'moment.',
          );
  }

  /// Stores the end and returns the row of the reply. A full disk must not keep
  /// the clients waiting for the end of the turn: then there is no such row, and
  /// the scheduler settles the prompt later.
  int? _tryStore(int? Function() body) {
    _turn.isOver = true;
    try {
      return _kernel.store.transaction(body);
    } on Object catch (error, stack) {
      _log.severe('The end of a turn could not be stored', error, stack);
      return null;
    }
  }

  int? _storePartial(String finish) => storePartial(
    _kernel,
    sessionId: _turn.sessionId,
    turnId: _turn.turnId,
    shown: _turn.shown,
    partial: _turn.partialText,
    reasoning: _turn.shownReasoning + _turn.partialReasoning,
    fragmentId: _turn.fragmentId,
    fragmentText: _turn.fragmentText,
    finish: finish,
    model: _turn.lastModel,
    isLoop: _turn.isPartialLoop,
  );

  void _settle(AdmissionOutcome outcome) => _kernel.store.admissions.settle(
    _turn.admissionId,
    outcome,
    now: _kernel.now,
  );

  void _deliver(String text, List<MediaPart> media) {
    final target = _turn.prompt.deliver;
    if (target == null || (text.trim().isEmpty && media.isEmpty)) return;
    _kernel.deliveries.enqueueNow(
      OutgoingMessage(
        target: target,
        text: text,
        media: media,
        isApproved: _turn.prompt.isDeliveryApproved,
      ),
      sessionId: _turn.sessionId,
      admissionId: _turn.admissionId,
    );
  }

  /// Whether [text] is the answer that the chat waits for. What a routine says
  /// while it waits for its helpers is not its result, and a routine reports
  /// once. That it has failed is told with its run, in words for people.
  bool _isForAnswer(String text) =>
      _turn.by.surface != Surface.scheduled ||
      !_kernel.subagents.isAwaited(_turn.sessionId) &&
          !text.trimLeft().startsWith(CronResult.failureToken);

  /// Notes that came too late to be read become the next prompts.
  void _returnNotes() {
    final admissions = _kernel.store.admissions;
    for (final (index, note)
        in admissions.takeNotes(_turn.admissionId).indexed) {
      admitNote(
        _kernel,
        note,
        note.prompt ??
            PromptSubmission(
              sessionId: _turn.sessionId,
              submissionId: note.submissionId ?? 'steer:${_turn.turnId}:$index',
              text: note.text,
              authorName: note.by.id == _turn.by.id
                  ? _turn.prompt.authorName
                  : null,
              deliver: _isForOthers(note.by) ? null : _turn.prompt.deliver,
            ),
        sessionId: _turn.sessionId,
        agentId: _turn.agent.id,
      );
    }
  }

  /// Whether the answer to a note of [author] would go to somebody the author did
  /// not write to: the owner said it in an app, while the turn answered a person
  /// in a messenger.
  bool _isForOthers(Principal author) {
    bool isInApp(Principal by) =>
        by.surface == Surface.app || by.surface == Surface.client;
    return isInApp(author) && !isInApp(_turn.by);
  }

  void _finish() {
    _kernel.turns.announce(_turn.sessionId);
    if (_turn.prompt.deliver != null) _kernel.deliveries.flush();
  }
}
