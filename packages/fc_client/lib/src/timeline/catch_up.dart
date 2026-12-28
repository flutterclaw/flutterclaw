import 'package:collection/collection.dart';
import 'package:fc_hermes/fc_hermes.dart';

import 'row_facts.dart';
import 'timeline_book.dart';
import 'tool_facts.dart';

/// The turn that ran when the machine was asked for the state of the chat.
typedef RunningTurn = ({int? generation, String? turnId, DateTime? startedAt});

/// Brings a book up to date with rows and events that were asked for one after
/// the other: first the rows, then the events.
///
/// Both tell a part of the turn that runs, and the events can begin anywhere in
/// it. This finds out from where on they say more than the rows.
final class CatchUp {
  CatchUp({
    required this._rows,
    required this._frames,
    this._running,
    this._position,
  });

  /// The end of the stored conversation.
  final List<HermesMessage> _rows;

  /// The latest events in order. Some can be older than the last rows, but none
  /// is missing between them.
  final List<HermesFrame> _frames;
  final RunningTurn? _running;

  /// The number of the last event before the machine said what runs. Only later
  /// ones are news.
  final int? _position;

  /// Whether the events reach back to something that the rows have, so that
  /// earlier ones would not tell more.
  bool get isConnected {
    if (_running == null) return true;
    final (:frames, :isOver) = _unstoredTurns();
    return isOver ||
        _startIn(frames) != null ||
        frames.any((frame) => _StoredSteps(_rows).hasCall(frame.event));
  }

  /// Shows the rows in [book], and calls [apply] for each event that says more
  /// than they do.
  void run(
    TimelineBook book, {
    required bool isStart,
    required int asOf,
    required void Function(HermesFrame frame) apply,
  }) {
    final running = _running;
    final (:frames, :isOver) = _unstoredTurns();
    if (isOver) book.stopRunning();
    book.showEnd(
      _rows,
      isStart: isStart,
      asOf: asOf,
      isRunning: running != null,
    );
    if (isOver) book.doubtEnd();
    final start = running == null || isOver ? null : _startIn(frames);
    HermesFrame? restarted;
    if (running != null && !isOver) {
      final isWhole =
          start != null && _hasFirstStep(frames.skip(frames.indexOf(start)));
      // The words of the user find the turn that they started by themselves,
      // unless the machine only goes on with it.
      if (start == null || _isOld(start) && !(isWhole && _isNamed(start))) {
        book.joinRunning(
          generation: running.generation,
          turnId: running.turnId,
          startedAt: running.startedAt,
        );
        restarted = start;
      }
    }
    for (final turn in frames.splitBefore(_startsTurn)) {
      final first = turn.first;
      if (!_startsTurn(first)) {
        _unstored(turn, book).forEach(apply);
        continue;
      }
      final rest = turn.sublist(1);
      final isHidden = !_isNamed(first);
      // What was there before a turn that nobody typed is not told again.
      final isRetold =
          _hasFirstStep(rest) &&
          (isHidden
              ? first == restarted && _isWhole(book)
              : !book.isOvertaken(
                  first.event as MessageStartEvent,
                  startedAt: first == start ? running?.startedAt : null,
                ));
      if (isRetold) book.restartTurn();
      apply(first);
      (isRetold ? rest : _unstored(rest, book, isHidden: isHidden)).forEach(
        apply,
      );
    }
  }

  /// Whether the rows have no more and no less than the turn that nobody typed
  /// and that runs. With a part of it, nobody can tell which of its steps the
  /// first row is about.
  static bool _isWhole(TimelineBook book) {
    final rows = book.storedPart(isHidden: true);
    return rows.length == book.storedPart().length &&
        (rows.firstOrNull?.part.canStartTurn ?? true);
  }

  static bool _startsTurn(HermesFrame frame) =>
      frame.event is MessageStartEvent;

  /// A message that leaves the line without a turn says so in the same way, but
  /// without a number.
  static bool _endsTurn(HermesFrame frame) => switch (frame.event) {
    MessageCompleteEvent(:final outcome) =>
      frame.executionGeneration != null || outcome != 'cancelled',
    _ => false,
  };

  bool _isOld(HermesFrame frame) {
    final (sequence, position) = (frame.sequence, _position);
    return sequence != null && position != null && sequence <= position;
  }

  static bool _isNamed(HermesFrame start) => switch (start.event) {
    final MessageStartEvent event =>
      event.userText != null ||
          event.displayText != null ||
          event.submissionId != null ||
          event.attachmentRefs.isNotEmpty,
    _ => false,
  };

  /// The frame with which the turn that runs began.
  static HermesFrame? _startIn(List<HermesFrame> frames) {
    final first = frames.firstWhereOrNull(
      (frame) => _startsTurn(frame) || _endsTurn(frame),
    );
    return first != null && _startsTurn(first) ? first : null;
  }

  /// Whether [turn] has everything since the turn began. It does not when the
  /// machine was started again and goes on with a turn, or when it follows one
  /// only since somebody looks at it. Then it says that a turn began, but its
  /// first step is not the first.
  static bool _hasFirstStep(Iterable<HermesFrame> turn) {
    for (final HermesFrame(:event) in turn) {
      if (event is AgentStepEvent) return event.iteration == 1;
      if (_isWriting(event) ||
          event is ToolStartEvent ||
          event is ToolCompleteEvent) {
        return false;
      }
    }
    return false;
  }

  /// The events without those of turns that the rows have to the end, and
  /// whether the one that ran is among these.
  ({List<HermesFrame> frames, bool isOver}) _unstoredTurns() {
    final isRunning = _running != null;
    // Everything that ended before the machine was asked is in the rows.
    final old =
        1 +
        _frames.lastIndexWhere(
          (frame) => _isOld(frame) && (!isRunning || _endsTurn(frame)),
        );
    final behind = 1 + _frames.lastIndexWhere(_isStoredEnd);
    return (
      frames: [
        for (final (index, frame) in _frames.indexed)
          if (index >= old && (index >= behind || !_isOfWork(frame.event)))
            frame,
      ],
      isOver: behind > old && _frames.getRange(old, behind).any(_endsTurn),
    );
  }

  /// Whether [frame] ends a turn whose end was stored when the rows were read.
  /// They can begin after it.
  bool _isStoredEnd(HermesFrame frame) {
    final end = frame.event;
    if (end is! MessageCompleteEvent || !_endsTurn(frame)) return false;
    final last = _rows.lastOrNull?.rowId;
    if (last == null) return false;
    if (end.assistantRowId case final reply?) {
      if (reply > last) return false;
      // The answer can have come before tools that only tidy up.
      final index = _rows.indexWhere((row) => row.rowId == reply);
      if (index < 0) return true;
      final results = {
        for (final row in _rows.skip(index))
          if (row.part == RowRole.toolResult) row.toolCallId,
      };
      return _rows[index].toolCalls.every((call) => results.contains(call.id));
    }
    final said = end.userRowId;
    if (said == null) return false;
    // It has no answer. So the reason has to be there, or what came next.
    return _rows.any(
      (row) =>
          (row.rowId ?? 0) > said &&
          switch (row.part) {
            RowRole.failure ||
            RowRole.user ||
            RowRole.hiddenPrompt ||
            RowRole.wakeUp => true,
            _ => false,
          },
    );
  }

  /// Events that make no sense without the turn they belong to.
  static bool _isOfWork(HermesEvent event) => switch (event) {
    MessageStartEvent() ||
    MessageCompleteEvent() ||
    MessageInterimEvent() ||
    ReasoningAvailableEvent() ||
    AgentStepEvent() ||
    ToolStartEvent() ||
    ToolProgressEvent() ||
    ToolCompleteEvent() ||
    TerminalOutputEvent() ||
    SubagentEvent() ||
    StatusUpdateEvent() => true,
    _ => _isWriting(event),
  };

  static bool _isWriting(HermesEvent event) =>
      event is ReasoningDeltaEvent ||
      event is MessageDeltaEvent ||
      event is ToolGeneratingEvent;

  /// The events of the turn that runs in [book] without what its rows have.
  Iterable<HermesFrame> _unstored(
    List<HermesFrame> turn,
    TimelineBook book, {
    bool isHidden = false,
  }) {
    final rows = book.storedPart(isHidden: isHidden);
    if (rows.isEmpty) return turn;
    final stored = _StoredSteps(rows);
    // Each step begins when the model is asked, which not all servers say.
    final steps = turn
        .splitBetween(
          (before, after) =>
              after.event is AgentStepEvent ||
              before.event is ToolCompleteEvent && _isWriting(after.event),
        )
        .toList();
    final hasUnusedCalls =
        stored.hasUnusedCalls(turn) && !_hasResultsOf(rows.last);
    final last = steps.lastIndexWhere(
      (step) =>
          stored.hasStep(step) || hasUnusedCalls && !stored.isBehind(step),
    );
    return [
      for (final (index, step) in steps.indexed)
        ...index > last ? step : step.whereNot((f) => stored.tells(f.event)),
    ];
  }

  /// Whether the machine told what became of all calls in [row]. When it was
  /// started again in between, it did so behind what others said.
  bool _hasResultsOf(HermesMessage row) {
    final results = {
      for (final other in _rows)
        if (other.part == RowRole.toolResult) other.toolCallId,
    };
    return row.toolCalls.every(
      (call) => isUniqueCall(call.id) && results.contains(call.id),
    );
  }
}

/// What [rows] have of a turn.
final class _StoredSteps {
  _StoredSteps(this.rows);

  final List<HermesMessage> rows;

  static const _sameJson = DeepCollectionEquality();

  /// Whether [said] is in the text that the machine counts as number [segment].
  /// Some machines count only texts, others also thoughts without one.
  bool _hasText(int segment, String said) {
    final steps = rows.where((row) => row.part == RowRole.agent);
    final texts = [
      for (final row in steps)
        if (row.storedText.trim().isNotEmpty) row,
    ];
    if (segment < texts.length) return true;
    final all = steps
        .where(
          (row) =>
              row.storedText.trim().isNotEmpty ||
              (row.storedReasoning?.trim().isNotEmpty ?? false),
        )
        .toList();
    return segment < all.length &&
        all[segment].storedText.contains(said.trim());
  }

  /// Whether the call that [event] is about is there. Some models use the id of
  /// a call again, so what it was called with has to be the same.
  bool hasCall(HermesEvent event) => rows.any((row) => _calls(row, event));

  static bool _calls(HermesMessage row, HermesEvent event) => switch (event) {
    ToolStartEvent(:final callId, :final arguments) ||
    ToolCompleteEvent(:final callId, :final arguments) => row.toolCalls.any(
      (call) =>
          call.id == callId &&
          (arguments.isEmpty || _sameJson.equals(call.arguments, arguments)),
    ),
    _ => false,
  };

  /// Whether the last thing that is there are calls of tools of which [frames]
  /// do not know. Then these do not go beyond that.
  bool hasUnusedCalls(List<HermesFrame> frames) =>
      rows.last.toolCalls.isNotEmpty &&
      !frames.any((frame) => _calls(rows.last, frame.event));

  /// Whether the model did [step] after the last thing that is there. Its words
  /// tell that, and as long as it has none, how often it was asked.
  bool isBehind(List<HermesFrame> step) {
    final (:thought, :text, segment: _) = _wordsOf(step);
    final last = rows.last;
    if (text.isNotEmpty) return !last.storedText.contains(text);
    if (thought.isNotEmpty) {
      return !(last.storedReasoning?.contains(thought) ?? false);
    }
    final steps = rows.where((row) => row.part == RowRole.agent).length;
    return switch (step.first.event) {
      AgentStepEvent(:final iteration) =>
        rows.first.part.canStartTurn && iteration > steps,
      _ => false,
    };
  }

  /// Whether the step that [frames] tell of is there. A thought alone can only
  /// be the end of a stored one.
  bool hasStep(List<HermesFrame> frames) {
    final (:thought, :text, :segment) = _wordsOf(frames);
    for (final HermesFrame(:event) in frames) {
      if (event
          case ToolStartEvent(:final callId) ||
              ToolCompleteEvent(:final callId)) {
        // A turn that others got ahead of counts texts that are not here.
        return segment == null || isUniqueCall(callId)
            ? hasCall(event)
            : _hasText(segment, text);
      }
    }
    if (segment != null) return _hasText(segment, text);
    return thought.isNotEmpty &&
        rows.any(
          (row) => row.storedReasoning?.trim().endsWith(thought) ?? false,
        );
  }

  /// What the model thinks and says in [step], as far as it is told there.
  static ({String thought, String text, int? segment}) _wordsOf(
    List<HermesFrame> step,
  ) {
    final thought = StringBuffer();
    final said = StringBuffer();
    int? number;
    for (final HermesFrame(:event) in step) {
      switch (event) {
        case MessageDeltaEvent(:final segment?, :final text?):
          number = segment;
          said.write(text);
        case MessageInterimEvent(:final segment?, :final text):
          number = segment;
          said
            ..clear()
            ..write(text);
        case ReasoningDeltaEvent(:final text):
          thought.write(text);
        default:
      }
    }
    return (thought: '$thought'.trim(), text: '$said'.trim(), segment: number);
  }

  /// Whether [event] says nothing new about a step that is there.
  bool tells(HermesEvent event) => switch (event) {
    AgentStepEvent() ||
    ReasoningDeltaEvent() ||
    ReasoningAvailableEvent() ||
    MessageDeltaEvent() ||
    MessageInterimEvent() ||
    ToolGeneratingEvent() ||
    ToolStartEvent() => true,
    // A call that no row has was made before the first of them.
    ToolCompleteEvent(:final callId) =>
      rows.any(
            (row) => row.part == RowRole.toolResult && row.toolCallId == callId,
          ) ||
          !rows.any((row) => row.toolCalls.any((call) => call.id == callId)),
    _ => false,
  };
}
