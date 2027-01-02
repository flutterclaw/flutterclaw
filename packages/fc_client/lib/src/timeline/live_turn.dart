import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../api/timeline.dart';
import 'failure_facts.dart';
import 'message_texts.dart';
import 'step_writer.dart';
import 'stretch.dart';
import 'tool_facts.dart';
import 'wait_words.dart';

/// The turn that runs: writes its events into the [stretch] at the end of the
/// chat.
final class LiveTurn {
  LiveTurn({
    required Stretch stretch,
    required List<Stretch> earlier,
    required this._file,
    required this._clock,
    this.turnId,
    this.generation,
    this.admissionId,
    this._tellsOldCalls = false,
  }) : _hadUses = earlier.any((stretch) => stretch.hadUses) {
    _continueIn(stretch);
    _writer.reopen();
    startedAt = _clock.now();
  }

  final FileMaker _file;
  final Clock _clock;
  final SegmentAssembler _segments = SegmentAssembler();
  late DateTime startedAt;
  String? turnId;
  int? generation;
  String? admissionId;

  /// What went wrong, when the machine said so before the end.
  TurnErrorEvent? error;

  late Stretch stretch;
  late StepWriter _writer;

  /// Uses of tools in earlier stretches of this turn.
  bool _hadUses;

  /// The model said something and went on, since the turn or this stretch began.
  bool _hasInterim = false;

  /// The machine goes on with a turn after it was started again. Until the model
  /// is asked, it says what became of calls that were made before.
  bool _tellsOldCalls;

  /// The machine said that the turn begins, or goes on.
  void begins({required bool tellsOldCalls}) => _tellsOldCalls = tellsOldCalls;

  /// The machine said what became of a tool that this turn had used before
  /// others had their say.
  void hadOldCall() => _hadUses = true;

  /// Events were missed. They can be the ones that said that the model was
  /// asked, and the rows tell what became of older calls.
  void missedEvents() => _tellsOldCalls = false;

  /// Goes on in [next], which has a part of what was in the last one.
  void moveTo(Stretch next) => _continueIn(next);

  void _continueIn(Stretch next) {
    _hasInterim = false;
    stretch = next;
    _writer = StepWriter(next, _file);
    next.isRunning = true;
  }

  /// Whether the model has read the results of all tools that were called, so
  /// that a note to it has its place here.
  bool get isBetweenSteps {
    final last = stretch.steps.lastOrNull;
    return last != null &&
        last.uses.isNotEmpty &&
        last.uses.every(
          (use) =>
              use is! ToolStep || use.state.index > StepState.running.index,
        );
  }

  /// The model goes on, so all tools have ended. Returns whether that was not
  /// known.
  bool endTools() {
    final hasChanged = _writer.endTools(stretch.steps.lastOrNull);
    if (hasChanged) stretch.touch();
    return hasChanged;
  }

  /// The user said something that the turn goes on with in [next].
  void goOnIn(Stretch next) {
    _hadUses = _hadUses || stretch.hadUses;
    _writer.end();
    stretch
      ..goesOn = true
      ..isRunning = false
      ..pause = null
      ..duration = _clock.now().difference(stretch.at ?? startedAt)
      ..touch();
    _continueIn(next);
  }

  /// Applies an event about the work. Returns whether an item changed; words
  /// that only made a text longer do not count.
  bool apply(HermesEvent event) {
    final before = stretch.steps.lastOrNull;
    var changed = _apply(event);
    // The event that says that the model goes on can be missed.
    final isNext = !identical(before, stretch.steps.lastOrNull);
    if (isNext && _writer.endTools(before)) changed = true;
    if (changed) stretch.touch();
    return changed;
  }

  bool _apply(HermesEvent event) {
    if (_isOfModel(event)) _tellsOldCalls = false;
    switch (event) {
      case AgentStepEvent():
        stretch.isAtBoundary = true;
        return false;
      case final MessageDeltaEvent delta:
        final piece = _segments.add(delta);
        if (piece == null) return false;
        final added = _writer.textAdded(
          piece.text,
          isNewSegment: piece.startsSegment,
          at: _clock.now(),
        );
        return _unpause() || added;
      case MessageInterimEvent(:final text):
        _hasInterim = true;
        return _writer.interimAdded(text, at: _clock.now());
      case ReasoningDeltaEvent(:final text):
        final added = _writer.thoughtAdded(text);
        return _unpause() || added;
      case ReasoningAvailableEvent(:final text):
        return _writer.thoughtDone(text);
      case ToolGeneratingEvent(:final name):
        final added = _writer.toolDrafted(name);
        return _unpause() || added;
      case final ToolStartEvent event:
        final added = _writer.toolStarted(
          event,
          at: _clock.now(),
          isOld: _tellsOldCalls,
        );
        return _unpause() || added;
      case final ToolProgressEvent event:
        return _writer.toolProgressed(event);
      case TerminalOutputEvent(:final processId, :final chunk):
        return _writer.toolWrote(processId, chunk);
      case final ToolCompleteEvent event:
        final facts = _writer.toolDone(
          event,
          at: _clock.now(),
          isOld: _tellsOldCalls,
        );
        if (facts != null && event.todos != null) {
          stretch.latestTodos = todosOf(event.todos!);
        }
        return facts != null;
      case final SubagentEvent event:
        return _writer.helperChanged(event);
      case ReasoningStartedEvent():
        final haveEnded = endTools();
        return _unpause() || haveEnded;
      case TurnFinishingEvent():
        // Nothing more is written, although the turn goes on for a while.
        final isWriting = stretch.steps.lastOrNull?.text?.live != null;
        if (isWriting) _writer.sealText();
        return _unpause() || isWriting;
      case final StatusUpdateEvent event:
        return _status(event);
      case ThinkingEvent(:final text):
        return _line(text);
      case final TurnErrorEvent event:
        error = event;
        return false;
      default:
        return false;
    }
  }

  static bool _isOfModel(HermesEvent event) => switch (event) {
    AgentStepEvent() ||
    MessageDeltaEvent() ||
    MessageInterimEvent() ||
    ReasoningStartedEvent() ||
    ReasoningDeltaEvent() ||
    ReasoningAvailableEvent() ||
    ToolGeneratingEvent() => true,
    _ => false,
  };

  bool _unpause() {
    if (stretch.pause == null) return false;
    stretch.pause = null;
    return true;
  }

  /// The wait that the line of the machine told of.
  WorkPause? _lineWait;

  /// The line that the machine shows while the model works is [text] now.
  bool _line(String text) {
    if (waitInLine(text) case final wait?) {
      final isNew = pauseFor(wait);
      if (isNew) _lineWait = wait;
      return isNew;
    }
    return switch (stretch.pause?.reason) {
      null || WorkPauseReason.user || WorkPauseReason.compaction => false,
      // Most lines only say that the model works, also before the next try.
      _ when text.isNotEmpty => _endLineWait(),
      _ => _unpause(),
    };
  }

  /// A wait that another event told of ends with another event.
  bool _endLineWait() => identical(stretch.pause, _lineWait) && _unpause();

  /// Takes the [line] that the machine showed when somebody came to the turn.
  bool joinWait(String line) {
    final hasChanged = line.isEmpty ? _endLineWait() : _line(line);
    if (hasChanged) stretch.touch();
    return hasChanged;
  }

  bool _status(StatusUpdateEvent event) {
    switch (event.kind) {
      case 'compacting' || 'compressing':
        return pauseFor(const WorkPause(WorkPauseReason.compaction));
      case 'compacted' || 'ready':
        return stretch.pause?.reason == WorkPauseReason.compaction &&
            _unpause();
    }
    final wait = waitOf(event, now: _clock.now());
    return wait != null && pauseFor(wait);
  }

  /// [pause] is null when it goes on. An answer of the user does not end a wait
  /// for something else.
  bool pauseFor(WorkPause? pause) {
    final current = stretch.pause;
    if (pause == null) {
      if (current?.reason != WorkPauseReason.user) return false;
      stretch.pause = null;
      return true;
    }
    if (current?.reason == pause.reason && current?.until == pause.until) {
      return false;
    }
    stretch
      ..pause = pause
      ..touch();
    return true;
  }

  /// The turn is over, as [event] says. The machine [storesStop] when somebody
  /// stopped it before it said anything.
  void complete(MessageCompleteEvent event, {required bool storesStop}) {
    final now = _clock.now();
    final failed = event.status == TurnStatus.error;
    if (event.isSilent && !failed) {
      _writer.forgetAnswer();
      stretch
        ..isOver = true
        ..isSilent = true;
      return _over(now);
    }
    final isEmpty = event.failureReason == 'empty_response';
    // A reason says more than the limit, which is often the same.
    final limit = failed || event.failureReason != null ? null : event.limit;
    final reason = limit == TurnLimit.steps
        ? 'step_limit'
        : event.failureReason;
    _thinkWhole(event.reasoning);
    final message = event.error ?? error?.message;
    final text = failed
        ? _partialOf(event, message)
        : isStopBeforeStart(event.text)
        ? ''
        : event.text;
    final hasReply = switch (event.status) {
      TurnStatus.complete => true,
      TurnStatus.interrupted =>
        storesStop || text.isNotEmpty || stretch.replyStep != null,
      TurnStatus.error => text.isNotEmpty,
    };
    if (!isEmpty && hasReply) {
      _writer.replyDone(
        text,
        end: switch (event.status) {
          TurnStatus.complete when limit == TurnLimit.tokens => ReplyEnd.cut,
          TurnStatus.complete => ReplyEnd.complete,
          TurnStatus.interrupted => ReplyEnd.stopped,
          TurnStatus.error => ReplyEnd.failed,
        },
        // A final text that was rewritten can share no word with what was
        // shown, so only the machine can tell that it is the same.
        wasShown:
            _hasInterim &&
            (event.wasPreviewed == true || event.wasReused == true),
        at: now,
        rowId: event.assistantRowId,
        model: event.model,
        standsInFor: event.standsInFor,
        effort: event.effort,
        footer: event.runtimeFooter,
        pictures: event.pictures,
      );
    }
    if (failed || isEmpty || isStepLimit(reason)) {
      stretch.failure = failureOf(
        id: stretch.failureId,
        at: now,
        surface: event.errorSurface ?? error?.surface,
        reason: reason ?? error?.code ?? 'unknown',
        message: isEmpty ? null : message,
        hadEffects: _hadUses || stretch.hadUses,
      );
    }
    stretch.isOver = true;
    _over(now);
  }

  /// The machine does not run it any more, but its end was not seen. The rows
  /// tell the rest.
  void vanished() {
    final now = _clock.now();
    _writer.sealText();
    final failure = error;
    if (failure != null) {
      stretch.failure = failureOf(
        id: stretch.failureId,
        at: now,
        surface: failure.surface,
        reason: failure.code ?? 'unknown',
        message: failure.message,
        hadEffects: _hadUses || stretch.hadUses,
      );
    }
    _over(now);
  }

  void _over(DateTime now) {
    _writer.end();
    stretch
      ..isRunning = false
      ..pause = null
      ..duration = now.difference(stretch.at ?? startedAt)
      ..touch();
  }

  void _thinkWhole(String? reasoning) {
    final whole = reasoning?.trim() ?? '';
    if (whole.isEmpty) return;
    final isKnown = stretch.steps.any(
      (step) => step.thought?.live == null && step.thought?.text == whole,
    );
    if (!isKnown) _writer.thoughtDone(whole);
  }

  /// What was written before the turn failed. The end of the text explains the
  /// failure, which has an item of its own.
  String _partialOf(MessageCompleteEvent event, String? message) {
    final streamed = stretch.replyStep?.text;
    if (event.isPartial && message != null && event.text.endsWith(message)) {
      return event.text.substring(0, event.text.length - message.length).trim();
    }
    return streamed?.live?.text ?? streamed?.text ?? '';
  }
}
