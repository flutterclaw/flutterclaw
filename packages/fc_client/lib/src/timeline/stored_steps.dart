import 'package:collection/collection.dart';
import 'package:fc_hermes/fc_hermes.dart';

import 'row_facts.dart';
import 'tool_facts.dart';

/// What [rows] have of a turn.
final class StoredSteps {
  StoredSteps(this.rows, {this.countsThoughts = false});

  final List<HermesMessage> rows;

  /// Whether the machine also counts a thought without a text as a text.
  final bool countsThoughts;

  static const _sameJson = DeepCollectionEquality();

  /// Whether the text that the machine counts as number [segment] is there. New
  /// words can begin like those of any other step, so they do not tell that.
  /// [offset] is where they begin in the text if nothing told its end.
  bool _hasText(int segment, int? offset) {
    final told = rows
        .where(
          (row) =>
              row.part == RowRole.agent &&
              (row.storedText.trim().isNotEmpty ||
                  countsThoughts &&
                      (row.storedReasoning?.trim().isNotEmpty ?? false)),
        )
        .skip(segment);
    if (told.isEmpty) return false;
    if (offset == null || told.first.toolCalls.isEmpty) return true;
    // The machine did not report it. Then it did not count it either, and the
    // offset goes on behind it, with an empty line in between.
    final whole = [
      if (segment > 0) '',
      for (final row in told) row.storedText.trim(),
    ].join('\n\n');
    return offset < whole.length;
  }

  /// Whether the call that [event] is about is there. Some models use the id of
  /// a call again, so what it was called with has to be the same.
  bool hasCall(HermesEvent event) => rows.any((row) => _calls(row, event));

  static bool _isCall(HermesEvent event) =>
      event is ToolStartEvent || event is ToolCompleteEvent;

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
  /// do not know. Then these do not go beyond that. A number without what was
  /// called says nothing.
  bool hasUnusedCalls(List<HermesFrame> frames) =>
      rows.last.toolCalls.isNotEmpty &&
      !frames.any(
        (frame) => switch (frame.event) {
          ToolStartEvent(:final callId, :final arguments) ||
          ToolCompleteEvent(:final callId, :final arguments) =>
            (arguments.isNotEmpty || isUniqueCall(callId)) &&
                _calls(rows.last, frame.event),
          _ => false,
        },
      );

  /// Whether the model did [step], which is not known, after the last thing that
  /// is there. Then it has a call that nothing in the turn has, or the machine
  /// counts it as a later one. If that says nothing, its words tell.
  bool isBehind(List<HermesFrame> step) {
    final (:thought, :text, :segment, :offset) = _wordsOf(step);
    final isNew =
        rows.first.part.canStartTurn &&
        step.any((frame) => _isCall(frame.event) && !hasCall(frame.event));
    if (isNew) return true;
    final last = rows.last;
    if (text.isNotEmpty) {
      return segment != null && _areCounted
          ? !_hasText(segment, offset)
          : !last.storedText.contains(text);
    }
    final steps = rows.where((row) => row.part == RowRole.agent).length;
    return switch (step.first.event) {
      AgentStepEvent(:final iteration) when _areCounted => iteration > steps,
      _ =>
        thought.isNotEmpty &&
            !(last.storedReasoning?.contains(thought) ?? false),
    };
  }

  /// Whether the machine began to count the steps and texts of the turn in
  /// [rows]. It goes on counting when it was started again and goes on with a
  /// turn.
  late final bool _areCounted =
      rows.first.part.canStartTurn && rows.first.part != RowRole.hiddenPrompt;

  /// Whether the step that [frames] tell of is there. A thought alone can only
  /// be the end of a stored one.
  bool hasStep(List<HermesFrame> frames) {
    final (:thought, :text, :segment, :offset) = _wordsOf(frames);
    for (final HermesFrame(:event) in frames) {
      if (event
          case ToolStartEvent(:final callId) ||
              ToolCompleteEvent(:final callId)) {
        // A turn that others got ahead of counts texts that are not here.
        if (segment == null || isUniqueCall(callId)) return hasCall(event);
        return _areCounted
            ? _hasText(segment, offset)
            : rows.any((row) => _tells(row, frames, thought, text));
      }
    }
    if (segment != null) {
      return _areCounted
          ? _hasText(segment, offset)
          : rows.any((row) => _tells(row, frames, thought, text));
    }
    return thought.isNotEmpty &&
        rows.any(
          (row) => row.storedReasoning?.trim().endsWith(thought) ?? false,
        );
  }

  /// Whether [row] has the [thought], the [text] and the calls of [step]. Words
  /// are told before they are stored, so only their start can be missing here.
  /// Of an answer, the end can be told later. What is written now can begin like
  /// something older.
  bool _tells(
    HermesMessage row,
    List<HermesFrame> step,
    String thought,
    String text,
  ) {
    final isAnswer = identical(row, rows.last) && row.toolCalls.isEmpty;
    final stored = row.storedText.trim();
    return row.part == RowRole.agent &&
        (isAnswer ? stored.contains(text) : stored.endsWith(text)) &&
        (row.storedReasoning ?? '').trim().endsWith(thought) &&
        step.every(
          (frame) => frame.event is! ToolStartEvent || _calls(row, frame.event),
        );
  }

  /// What the model thinks and says in [step], as far as it is told there. The
  /// offset is null when the end of the text was told.
  static ({String thought, String text, int? segment, int? offset}) _wordsOf(
    List<HermesFrame> step,
  ) {
    final thought = StringBuffer();
    final said = StringBuffer();
    int? number;
    int? start;
    var isOver = false;
    for (final HermesFrame(:event) in step) {
      switch (event) {
        case MessageDeltaEvent(:final segment?, :final text?, :final offset):
          number = segment;
          start ??= offset;
          said.write(text);
        case MessageInterimEvent(:final segment?, :final text):
          number = segment;
          isOver = true;
          said
            ..clear()
            ..write(text);
        case ReasoningDeltaEvent(:final text):
          thought.write(text);
        default:
      }
    }
    return (
      thought: '$thought'.trim(),
      text: '$said'.trim(),
      segment: number,
      offset: isOver ? null : start,
    );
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
